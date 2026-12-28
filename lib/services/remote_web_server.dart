import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import '../models/chat_models.dart';
import '../state/chat_controller.dart';
import 'app_config.dart';

class RemoteWebServer {
  RemoteWebServer({
    required this.controller,
    this.port = 47832,
    this.onStateChanged,
  });

  final ChatController controller;
  final int port;
  final void Function()? onStateChanged;

  HttpServer? _server;
  HttpServer? _tailscaleServer;
  String? _tailscaleIp;
  String? _token;
  final Set<WebSocket> _clients = {};
  bool _isRunning = false;
  Timer? _throttleTimer;
  DateTime _lastBroadcast = DateTime.fromMillisecondsSinceEpoch(0);
  bool _lastBusy = false;
  String? _lastPayload;

  bool get isRunning => _isRunning;
  String? get token => _token;
  String get localUrl => 'http://127.0.0.1:$port/?token=${_token ?? ''}';
  String? get tailscaleUrl => _tailscaleIp == null
      ? null
      : 'http://$_tailscaleIp:$port/?token=${_token ?? ''}';

  Future<void> start() async {
    if (_isRunning) return;
    _token ??= await _loadOrCreateToken();
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    _isRunning = true;
    controller.addListener(_broadcastState);
    unawaited(_serveLoop(_server!));
    onStateChanged?.call();

    final tsIp = await _findTailscaleIp();
    if (tsIp != null) {
      try {
        _tailscaleIp = tsIp;
        _tailscaleServer = await HttpServer.bind(InternetAddress(tsIp), port);
        unawaited(_serveLoop(_tailscaleServer!));
      } catch (_) {
        _tailscaleIp = null;
      }
      onStateChanged?.call();
    }
  }

  Future<String?> _findTailscaleIp() async {
    try {
      final ifaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final iface in ifaces) {
        if (iface.name == 'tailscale0' && iface.addresses.isNotEmpty) {
          return iface.addresses.first.address;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> stop() async {
    _isRunning = false;
    _throttleTimer?.cancel();
    _throttleTimer = null;
    controller.removeListener(_broadcastState);
    for (final ws in _clients.toList()) {
      await ws.close();
    }
    _clients.clear();
    await _server?.close(force: true);
    _server = null;
    await _tailscaleServer?.close(force: true);
    _tailscaleServer = null;
    onStateChanged?.call();
  }

  Future<String> _loadOrCreateToken() async {
    final file = File(p.join(AppConfig.stateDir, 'remote_token'));
    if (await file.exists()) {
      final existing = (await file.readAsString()).trim();
      if (existing.length >= 24) return existing;
    }
    final rng = Random.secure();
    final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
    final generated = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    await file.parent.create(recursive: true);
    await file.writeAsString(generated);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', file.path]);
      } catch (_) {}
    }
    return generated;
  }

  bool _constantTimeEquals(String a, String b) {
    final ab = utf8.encode(a);
    final bb = utf8.encode(b);
    if (ab.length != bb.length) return false;
    var diff = 0;
    for (var i = 0; i < ab.length; i++) {
      diff |= ab[i] ^ bb[i];
    }
    return diff == 0;
  }

  bool _isAuthorized(HttpRequest req) {
    final t = _token;
    if (t == null || t.isEmpty) return false;
    final queryToken = req.uri.queryParameters['token'];
    if (queryToken != null && _constantTimeEquals(queryToken, t)) return true;
    final auth = req.headers.value(HttpHeaders.authorizationHeader);
    if (auth != null && _constantTimeEquals(auth, 'Bearer $t')) return true;
    for (final c in req.cookies) {
      if (c.name == 'andy_remote' && _constantTimeEquals(c.value, t)) {
        return true;
      }
    }
    return false;
  }

  bool _isAllowedOrigin(HttpRequest req) {
    final origin = req.headers.value('origin');
    if (origin == null || origin.isEmpty) return true;
    final originUri = Uri.tryParse(origin);
    if (originUri == null) return false;
    final hostHeader = req.headers.value(HttpHeaders.hostHeader);
    if (hostHeader == null || hostHeader.isEmpty) return false;
    final expectedHost = Uri.tryParse('http://$hostHeader')?.host.toLowerCase();
    if (expectedHost == null || expectedHost.isEmpty) return false;
    return originUri.host.toLowerCase() == expectedHost;
  }

  Future<void> _serveLoop(HttpServer server) async {
    await for (final req in server) {
      if (!_isAuthorized(req)) {
        req.response.statusCode = HttpStatus.unauthorized;
        req.response.write('Unauthorized');
        await req.response.close();
        continue;
      }

      if (req.uri.path == '/ws' && WebSocketTransformer.isUpgradeRequest(req)) {
        if (!_isAllowedOrigin(req)) {
          req.response.statusCode = HttpStatus.forbidden;
          req.response.write('Forbidden origin');
          await req.response.close();
          continue;
        }
        final ws = await WebSocketTransformer.upgrade(req);
        _clients.add(ws);
        ws.add(jsonEncode(_buildSnapshot()));
        ws.listen(
          (data) => _handleWsMessage(data),
          onDone: () => _clients.remove(ws),
          onError: (_) => _clients.remove(ws),
        );
        continue;
      }

      if (req.uri.path == '/' || req.uri.path == '/index.html') {
        final queryToken = req.uri.queryParameters['token'];
        if (queryToken == _token) {
          req.response.cookies.add(
            Cookie('andy_remote', _token!)
              ..httpOnly = true
              ..path = '/'
              ..sameSite = SameSite.lax,
          );
        }
        req.response.headers.contentType = ContentType.html;
        req.response.write(_mobileHtml);
        await req.response.close();
        continue;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    }
  }

  void _handleWsMessage(dynamic raw) {
    try {
      final map = jsonDecode(raw as String);
      if (map is! Map<String, dynamic>) return;
      final type = map['type'] as String?;
      switch (type) {
        case 'send':
          final text = map['text'] as String? ?? '';
          final client = map['client'] as String? ?? 'Web Browser';
          if (text.trim().isNotEmpty || controller.attachments.isNotEmpty) {
            unawaited(controller.sendPrompt(text, sourceLabel: client));
          }
          break;
        case 'stop':
          controller.stopGeneration();
          break;
        case 'newChat':
          unawaited(controller.newChat());
          break;
        case 'removeQueue':
          final idx = map['index'];
          if (idx is int) {
            controller.removeQueuedPrompt(idx);
          }
          break;
        case 'removeAttachment':
          final idx = map['index'];
          if (idx is int) {
            controller.removeAttachmentAt(idx);
          }
          break;
        case 'uploadImage':
          unawaited(_handleImageUpload(map));
          break;
        case 'permission':
          final toolCallId = map['toolCallId'] as String? ?? '';
          final allow = map['allow'] == true;
          final always = map['always'] == true;
          final allowAll = map['allowAll'] == true;
          for (final msg in controller.messages) {
            for (final req in msg.permissionRequests) {
              if (req.toolCallId == toolCallId && !req.isResolved) {
                controller.resolvePermission(
                  req,
                  allow: allow,
                  alwaysForSession: always,
                  allowAllForSession: allowAll,
                );
                return;
              }
            }
          }
          break;
      }
    } catch (_) {}
  }

  Future<void> _handleImageUpload(Map<String, dynamic> map) async {
    try {
      final rawData = map['data'] as String? ?? '';
      final rawName = map['name'] as String? ?? 'mobile-image.png';
      if (rawData.isEmpty) return;
      final b64 = rawData.contains(',') ? rawData.split(',').last : rawData;
      const maxDecodedBytes = 10 * 1024 * 1024;
      if (b64.length > (maxDecodedBytes * 4 ~/ 3) + 4) return;
      final bytes = base64Decode(b64);
      if (bytes.isEmpty || bytes.length > maxDecodedBytes) return;

      final dir = Directory(p.join(AppConfig.stateDir, 'clipboard'));
      await dir.create(recursive: true);
      final safeExt = p.extension(rawName).toLowerCase();
      final ext = {'.png', '.jpg', '.jpeg', '.webp', '.gif'}.contains(safeExt)
          ? safeExt
          : '.png';
      final fileName = 'mobile-${DateTime.now().millisecondsSinceEpoch}$ext';
      final outPath = p.join(dir.path, fileName);
      await File(outPath).writeAsBytes(bytes);

      controller.addAttachment(
        AttachmentItem(
          category: AttachmentCategory.img,
          name: p.basename(rawName),
          path: outPath,
        ),
      );
    } catch (_) {}
  }

  void _broadcastState() {
    if (_clients.isEmpty) return;
    final hasPendingPerm = controller.messages.any(
      (m) => m.permissionRequests.any((r) => !r.isResolved),
    );
    final busyChanged = controller.isBusy != _lastBusy;
    final now = DateTime.now();
    final elapsedMs = now.difference(_lastBroadcast).inMilliseconds;

    if (hasPendingPerm || busyChanged || elapsedMs >= 250) {
      _throttleTimer?.cancel();
      _throttleTimer = null;
      _sendNow();
      return;
    }

    _throttleTimer ??= Timer(
      Duration(milliseconds: 250 - elapsedMs),
      () {
        _throttleTimer = null;
        _sendNow();
      },
    );
  }

  void _sendNow() {
    if (_clients.isEmpty) return;
    _lastBroadcast = DateTime.now();
    _lastBusy = controller.isBusy;
    final payload = jsonEncode(_buildSnapshot());
    if (payload == _lastPayload) return;
    _lastPayload = payload;
    for (final ws in _clients.toList()) {
      try {
        ws.add(payload);
      } catch (_) {
        _clients.remove(ws);
      }
    }
  }

  Map<String, dynamic> _buildSnapshot() {
    return {
      'type': 'state',
      'title': controller.chatTitle,
      'isBusy': controller.isBusy,
      'busyLabel': controller.busyPhaseLabel,
      'busyElapsed': controller.busyElapsedSeconds.floor(),
      'backend': controller.backendMode.name,
      'userLabel': controller.userDisplayName,
      'contextUsed': controller.contextUsed,
      'contextSize': controller.contextSize,
      'fallbackRemainingSec': controller.fallbackRemaining?.inSeconds ?? 0,
      'todayTokens': controller.todayUsage.totalTokens,
      'queuedCount': controller.queuedPrompts.length,
      'attachments': controller.attachments
          .map((a) => {'label': a.category.label, 'name': a.name})
          .toList(),
      'queued': controller.queuedPrompts
          .map((q) => q.text.isNotEmpty
              ? q.text
              : '${q.attachments.length} attachment(s)')
          .toList(),
      'messages': controller.messages
          .map((m) => {
                'id': m.id,
                'isUser': m.isUser,
                'text': m.text,
                'isStreaming': m.isStreaming,
                'modelLabel': m.modelLabel,
                'attachments': m.attachments
                    .map((a) => {'label': a.category.label, 'name': a.name})
                    .toList(),
                'thinking': m.thinking == null
                    ? null
                    : {
                        'isLive': m.thinking!.isLive,
                        'summaryLabel': m.thinking!.summaryLabel,
                      },
                'toolCount': m.toolSteps.length,
                'permissions': m.permissionRequests
                    .map((r) => {
                          'toolCallId': r.toolCallId,
                          'title': r.title,
                          'commandSummary': r.commandSummary,
                          'ruleLabel': r.ruleLabel,
                          'isResolved': r.isResolved,
                          'decisionText': r.decisionText,
                        })
                    .toList(),
              })
          .toList(),
    };
  }

  static const String _mobileHtml = r'''<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, interactive-widget=resizes-content">
<title>Andy Remote</title>
<style>
  :root {
    --bg:#000000; --surface:#0A0A0A; --user:#161513; --border-user:#332E26;
    --assistant:#0B0C0E; --border-assistant:#222428; --border:#222222;
    --text-user:#FBF1C7; --text-reply:#EBDBB2; --heading:#FABD2F; --bold:#FE8019;
    --code-bg:#050505; --meta-bg:#0B0B0B; --muted:#A89984; --dim:#756D65;
    --accent:#FABD2F; --green:#B8BB26; --red:#FB4934;
  }
  * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
  html, body { margin:0; padding:0; width:100%; height:100dvh; overflow:hidden; position:fixed; inset:0; background:var(--bg); color:var(--text-reply); font-family:'Inter',system-ui,-apple-system,sans-serif; display:flex; flex-direction:column; overscroll-behavior:none; }
  header { position:relative; flex-shrink:0; padding:12px 14px; background:var(--surface); border-bottom:1px solid var(--border); display:flex; justify-content:space-between; align-items:center; gap:8px; }
  header.busy::after { content:''; position:absolute; left:0; right:0; bottom:0; height:2px; background:linear-gradient(90deg,transparent,var(--accent),transparent); animation:shimmer 1.2s linear infinite; }
  @keyframes shimmer { 0%{opacity:.25} 50%{opacity:1} 100%{opacity:.25} }
  header .brand { display:flex; align-items:center; gap:8px; flex:1; min-width:0; }
  header .title { font-weight:700; font-size:15px; color:var(--text-user); white-space:nowrap; }
  .hdr-right { display:flex; align-items:center; gap:6px; flex-shrink:0; }
  header .badge { font-size:11px; padding:4px 9px; border-radius:999px; background:#1b1810; color:var(--accent); border:1px solid rgba(250,189,47,.35); white-space:nowrap; }
  #new-btn { background:#141414; color:var(--text-user); border:1px solid var(--border); border-radius:999px; padding:4px 10px; font-size:11.5px; font-weight:600; min-height:28px; }
  #msgs { flex:1; overflow-y:auto; -webkit-overflow-scrolling:touch; padding:14px 12px 18px; display:flex; flex-direction:column; gap:14px; }
  .msg { max-width:92%; padding:11px 14px; border-radius:15px; font-size:15px; line-height:1.55; word-break:break-word; }
  .user { align-self:flex-end; background:var(--user); border:1px solid var(--border-user); color:var(--text-user); border-bottom-right-radius:4px; white-space:pre-wrap; }
  .andy { align-self:flex-start; background:var(--assistant); border:1px solid var(--border-assistant); color:var(--text-reply); border-bottom-left-radius:4px; }
  .meta { font-size:10.5px; font-weight:600; letter-spacing:.5px; color:var(--dim); margin-bottom:5px; }
  .think { display:inline-flex; align-items:center; gap:7px; padding:5px 9px; margin-bottom:8px; border-radius:8px; background:var(--meta-bg); border:1px solid var(--border); font-size:12px; color:var(--muted); }
  .dot { width:7px; height:7px; border-radius:50%; background:var(--accent); }
  .dot.live { animation:pulse 1s ease-in-out infinite; }
  @keyframes pulse { 0%,100%{opacity:.3;transform:scale(.85)} 50%{opacity:1;transform:scale(1.1)} }
  #busy-dots { display:none; align-items:center; gap:4px; padding:0 4px; }
  #busy-dots span { width:5.5px; height:5.5px; border-radius:50%; background:var(--accent); animation:dotwave 1.1s ease-in-out infinite; }
  #busy-dots span:nth-child(2) { animation-delay:.16s; }
  #busy-dots span:nth-child(3) { animation-delay:.32s; }
  @keyframes dotwave { 0%,100%{opacity:.35;transform:translateY(0) scale(.8)} 50%{opacity:1;transform:translateY(-3px) scale(1.1)} }
  .md h1,.md h2,.md h3 { color:var(--heading); font-size:16px; margin:8px 0 4px; }
  .md strong { color:var(--bold); }
  .md code { font-family:'JetBrains Mono',monospace; font-size:12.5px; background:var(--code-bg); color:var(--text-user); padding:1px 5px; border-radius:5px; border:1px solid var(--border); }
  .md pre { position:relative; margin:8px 0; padding:26px 12px 10px; background:var(--code-bg); border:1px solid var(--border); border-radius:8px; overflow-x:auto; }
  .md pre code { border:none; padding:0; background:transparent; display:block; white-space:pre; }
  .copy-btn { position:absolute; top:6px; right:6px; min-height:22px; padding:2px 8px; font-size:11px; font-weight:600; border-radius:5px; background:#141414; color:var(--muted); border:1px solid var(--border); }
  .link-pill { display:inline-block; padding:1px 7px; border-radius:5px; background:rgba(250,189,47,.14); color:var(--accent); font-size:13px; font-weight:500; text-decoration:none; }
  .li { display:flex; align-items:flex-start; gap:7px; padding-left:4px; }
  .bul { color:var(--accent); font-weight:700; }
  footer { padding:10px 12px calc(10px + env(safe-area-inset-bottom)); background:var(--surface); border-top:1px solid var(--border); display:flex; gap:8px; align-items:flex-end; }
  textarea { flex:1; min-width:0; height:42px; background:var(--code-bg); color:var(--text-user); border:1px solid var(--border); border-radius:12px; padding:10px 12px; font-size:15px; line-height:1.4; resize:none; min-height:42px; max-height:120px; font-family:inherit; }
  textarea:focus { outline:none; border-color:var(--accent); }
  button { border:none; border-radius:12px; padding:10px 14px; min-height:42px; font-weight:700; font-size:14px; cursor:pointer; touch-action:manipulation; }
  #send { background:var(--accent); color:#111216; }
  #stop { background:var(--red); color:#fff; display:none; }
  #img-btn { background:#141414; color:var(--accent); border:1px solid var(--border); padding:10px 13px; font-size:17px; line-height:1; }
  .perm { margin-top:8px; padding:10px; border-radius:9px; background:var(--meta-bg); border:1px solid rgba(250,189,47,.35); }
  .perm-title { font-size:12px; font-weight:700; color:var(--heading); margin-bottom:4px; }
  .perm-cmd { font-family:'JetBrains Mono',monospace; font-size:12px; color:var(--text-user); margin-bottom:8px; white-space:pre-wrap; }
  .perm-btns { display:flex; gap:8px; flex-wrap:wrap; }
  .perm-btns button { padding:7px 12px; font-size:12.5px; border-radius:8px; }
  .btn-allow { background:var(--accent); color:#111216; }
  .btn-always { background:#1c1c1c; color:var(--text-user); border:1px solid var(--border); }
  .btn-deny { background:#2a1212; color:var(--red); border:1px solid rgba(251,73,52,.35); }
  .perm-collapsed { margin-bottom:8px; padding:6px 10px; border-radius:8px; background:var(--meta-bg); border:1px solid var(--border); font-size:11.5px; color:var(--muted); }
  .perm-collapsed summary { cursor:pointer; list-style:none; display:flex; align-items:center; justify-content:space-between; }
  .perm-collapsed .perm-cmd { margin:6px 0 2px; font-size:11.5px; }
  .msg-atts { display:flex; flex-wrap:wrap; gap:5px; margin-bottom:6px; }
  .msg-att { font-size:11px; padding:2px 7px; border-radius:6px; background:rgba(250,189,47,.12); border:1px solid rgba(250,189,47,.3); color:var(--accent); }
  #queue-bar { display:none; padding:6px 12px; background:var(--surface); border-top:1px solid var(--border); gap:6px; flex-wrap:wrap; }
  .q-chip { display:inline-flex; align-items:center; gap:6px; padding:4px 8px; border-radius:7px; background:rgba(250,189,47,.14); border:1px solid rgba(250,189,47,.35); font-size:12px; color:var(--text-user); max-width:100%; }
  .q-tag { font-size:10px; font-weight:700; color:var(--accent); letter-spacing:.4px; }
  .q-txt { overflow:hidden; text-overflow:ellipsis; white-space:nowrap; max-width:200px; }
  .q-x { color:var(--muted); cursor:pointer; font-size:14px; line-height:1; }
</style>
</head>
<body>
<header id="hdr">
  <div class="brand">
    <svg width="18" height="18" viewBox="0 0 24 24" fill="none" aria-hidden="true">
      <path d="M12 2L14.8 9.2L22 12L14.8 14.8L12 22L9.2 14.8L2 12L9.2 9.2L12 2Z" fill="#FABD2F"/>
    </svg>
    <div class="title" id="title">Andy</div>
  </div>
  <div class="hdr-right">
    <div class="badge" id="badge">connecting...</div>
    <button id="new-btn" title="New Chat">+ New</button>
  </div>
</header>
<div id="msgs"></div>
<div id="queue-bar"></div>
<footer>
  <input type="file" id="img-in" accept="image/*" multiple style="display:none">
  <button id="img-btn" title="Attach image">+</button>
  <textarea id="input" rows="1" placeholder="Message Andy..."></textarea>
  <div id="busy-dots" aria-hidden="true"><span></span><span></span><span></span></div>
  <button id="stop">Stop</button>
  <button id="send">Send</button>
</footer>
<script>
  const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
  let ws;
  function connect() {
    ws = new WebSocket(proto + '//' + location.host + '/ws' + location.search);
    ws.onclose = () => {
      badgeEl.textContent = 'reconnecting...';
      setTimeout(connect, 2000);
    };
    ws.onmessage = onMsg;
  }
  const hdrEl = document.getElementById('hdr');
  const msgsEl = document.getElementById('msgs');
  const qBar = document.getElementById('queue-bar');
  const titleEl = document.getElementById('title');
  const badgeEl = document.getElementById('badge');
  const inputEl = document.getElementById('input');
  const imgBtn = document.getElementById('img-btn');
  const imgIn = document.getElementById('img-in');
  const sendBtn = document.getElementById('send');
  const stopBtn = document.getElementById('stop');
  const busyDots = document.getElementById('busy-dots');
  const newBtn = document.getElementById('new-btn');

  let firstLoad = true;
  let hasPendingAtt = false;
  let localElapsed = 0;
  let localBusyLabel = 'Working';
  let localBackend = '';
  let localQueued = 0;
  let busyTimer = null;
  function updateBadge() {
    const tLabel = localElapsed >= 60 ? Math.floor(localElapsed / 60) + 'm ' + (localElapsed % 60) + 's' : localElapsed + 's';
    const bText = busyTimer ? (localBusyLabel + ' · ' + tLabel + ' · ') : '';
    badgeEl.textContent = bText + localBackend + (localQueued ? ' · ' + localQueued + ' queued' : '');
  }
  if (window.visualViewport) {
    const syncVp = () => {
      document.body.style.height = window.visualViewport.height + 'px';
      window.scrollTo(0, 0);
    };
    window.visualViewport.addEventListener('resize', syncVp);
    window.visualViewport.addEventListener('scroll', syncVp);
  }
  function copyCode(btn) {
    const code = btn.nextElementSibling ? btn.nextElementSibling.textContent : '';
    navigator.clipboard.writeText(code).then(() => {
      btn.textContent = 'Copied';
      setTimeout(() => { btn.textContent = 'Copy'; }, 1200);
    });
  }
  function esc(s) {
    return s.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
  }
  function renderMd(raw) {
    let out = esc(raw);
    out = out.replace(/```[\w-]*\n([\s\S]*?)```/g, (_, c) => '<pre><button class="copy-btn" onclick="copyCode(this)">Copy</button><code>' + c + '</code></pre>');
    out = out.replace(/^###?\s+(.+)$/gm, '<h3>$1</h3>');
    out = out.replace(/^- (.+)$/gm, '<div class="li"><span class="bul">•</span><span>$1</span></div>');
    out = out.replace(/\[([^\]]+)\]\((https?:\/\/[^)\s"']+)\)/g, '<a class="link-pill" href="$2" target="_blank" rel="noopener noreferrer">$1</a>');
    out = out.replace(/\[([^\]]+)\]\((file:\/\/[^)\s"']+)\)/g, '<span class="link-pill">$1</span>');
    out = out.replace(/\*\*([^*\n]+)\*\*/g, '<strong>$1</strong>');
    out = out.replace(/`([^`\n]+)`/g, '<code>$1</code>');
    return out.replace(/\n/g, '<br>').replace(/<\/div><br>/g, '</div>').replace(/<\/h3><br>/g, '</h3>');
  }

  function onMsg(ev) {
    const s = JSON.parse(ev.data);
    if (s.type !== 'state') return;
    hdrEl.classList.toggle('busy', !!s.isBusy);
    localElapsed = Number(s.busyElapsed || 0);
    localBusyLabel = s.busyLabel || 'Working';
    localBackend = s.backend || '';
    localQueued = Number(s.queuedCount || 0);
    if (s.isBusy && !busyTimer) {
      busyTimer = setInterval(() => { localElapsed++; updateBadge(); }, 1000);
    } else if (!s.isBusy && busyTimer) {
      clearInterval(busyTimer);
      busyTimer = null;
    }
    updateBadge();
    busyDots.style.display = s.isBusy ? 'inline-flex' : 'none';
    stopBtn.style.display = s.isBusy ? 'inline-block' : 'none';
    sendBtn.textContent = s.isBusy ? 'Queue' : 'Send';
    const nearBottom = firstLoad || (msgsEl.scrollHeight - msgsEl.scrollTop - msgsEl.clientHeight < 100);
    firstLoad = false;
    qBar.innerHTML = '';
    const hasAtt = Array.isArray(s.attachments) && s.attachments.length;
    hasPendingAtt = !!hasAtt;
    const hasQ = Array.isArray(s.queued) && s.queued.length;
    if (hasAtt || hasQ) {
      qBar.style.display = 'flex';
      if (hasAtt) {
        s.attachments.forEach((a, idx) => {
          const chip = document.createElement('div');
          chip.className = 'q-chip';
          const tag = document.createElement('span');
          tag.className = 'q-tag';
          tag.textContent = a.label || 'IMG';
          const txt = document.createElement('span');
          txt.className = 'q-txt';
          txt.textContent = a.name || 'image';
          const x = document.createElement('span');
          x.className = 'q-x';
          x.textContent = '×';
          x.onclick = () => ws.send(JSON.stringify({ type: 'removeAttachment', index: idx }));
          chip.appendChild(tag);
          chip.appendChild(txt);
          chip.appendChild(x);
          qBar.appendChild(chip);
        });
      }
      if (hasQ) {
        s.queued.forEach((qt, idx) => {
          const chip = document.createElement('div');
          chip.className = 'q-chip';
          const tag = document.createElement('span');
          tag.className = 'q-tag';
          tag.textContent = 'QUEUED';
          const txt = document.createElement('span');
          txt.className = 'q-txt';
          txt.textContent = qt;
          const x = document.createElement('span');
          x.className = 'q-x';
          x.textContent = '×';
          x.onclick = () => ws.send(JSON.stringify({ type: 'removeQueue', index: idx }));
          chip.appendChild(tag);
          chip.appendChild(txt);
          chip.appendChild(x);
          qBar.appendChild(chip);
        });
      }
    } else {
      qBar.style.display = 'none';
    }
    msgsEl.innerHTML = '';
    let hasPendingPerm = false;
    for (const m of s.messages) {
      const wrap = document.createElement('div');
      wrap.className = 'msg ' + (m.isUser ? 'user' : 'andy');
      const meta = document.createElement('div');
      meta.className = 'meta';
      meta.textContent = m.isUser ? (s.userLabel || 'YOU') : ('ANDY' + (m.modelLabel ? ' · ' + m.modelLabel : ''));
      wrap.appendChild(meta);
      if (!m.isUser && (m.thinking || m.isStreaming)) {
        const th = document.createElement('div');
        th.className = 'think';
        const dot = document.createElement('span');
        dot.className = 'dot' + ((m.thinking && m.thinking.isLive) || m.isStreaming ? ' live' : '');
        const lbl = document.createElement('span');
        lbl.textContent = (m.thinking && m.thinking.summaryLabel) ? m.thinking.summaryLabel : 'Thinking...';
        th.appendChild(dot);
        th.appendChild(lbl);
        if (m.toolCount) {
          const tc = document.createElement('span');
          tc.textContent = ' · ' + m.toolCount + ' tool' + (m.toolCount > 1 ? 's' : '');
          th.appendChild(tc);
        }
        wrap.appendChild(th);
      }
      if (Array.isArray(m.permissions) && m.permissions.length) {
        const resolved = m.permissions.filter(p => p.isResolved);
        const pending = m.permissions.filter(p => !p.isResolved);
        if (resolved.length) {
          const det = document.createElement('details');
          det.className = 'perm-collapsed';
          const sum = document.createElement('summary');
          sum.textContent = resolved.length + ' permission' + (resolved.length > 1 ? 's' : '') + ' resolved';
          det.appendChild(sum);
          for (const p of resolved) {
            const pc = document.createElement('div');
            pc.className = 'perm-cmd';
            pc.textContent = (p.title || 'Permission') + ' · ' + (p.decisionText || 'Resolved');
            det.appendChild(pc);
          }
          wrap.appendChild(det);
        }
        for (const p of pending) {
          hasPendingPerm = true;
          const card = document.createElement('div');
          card.className = 'perm';
          const pt = document.createElement('div');
          pt.className = 'perm-title';
          pt.textContent = p.title || 'Permission Required';
          const pc = document.createElement('div');
          pc.className = 'perm-cmd';
          pc.textContent = p.commandSummary || '';
          card.appendChild(pt);
          card.appendChild(pc);
          const btns = document.createElement('div');
          btns.className = 'perm-btns';
          const mkBtn = (label, cls, allow, always, allowAll) => {
            const b = document.createElement('button');
            b.className = cls;
            b.textContent = label;
            b.onclick = () => ws.send(JSON.stringify({
              type: 'permission', toolCallId: p.toolCallId, allow, always, allowAll
            }));
            return b;
          };
          btns.appendChild(mkBtn('Allow', 'btn-allow', true, false, false));
          btns.appendChild(mkBtn('Always', 'btn-always', true, true, false));
          btns.appendChild(mkBtn('Allow All', 'btn-always', true, false, true));
          btns.appendChild(mkBtn('Deny', 'btn-deny', false, false, false));
          card.appendChild(btns);
          wrap.appendChild(card);
        }
      }
      const body = document.createElement('div');
      if (Array.isArray(m.attachments) && m.attachments.length) {
        const atts = document.createElement('div');
        atts.className = 'msg-atts';
        for (const a of m.attachments) {
          const pill = document.createElement('span');
          pill.className = 'msg-att';
          pill.textContent = (a.label || 'FILE') + ' · ' + (a.name || '');
          atts.appendChild(pill);
        }
        wrap.appendChild(atts);
      }
      if (m.isUser) {
        body.textContent = m.text || '';
      } else {
        body.className = 'md';
        body.innerHTML = m.text ? renderMd(m.text) : (m.isStreaming ? 'Thinking...' : '');
      }
      wrap.appendChild(body);
      msgsEl.appendChild(wrap);
    }
    if (nearBottom || hasPendingPerm) msgsEl.scrollTop = msgsEl.scrollHeight;
  }
  connect();

  const clientKind = /Android|iPhone|iPad|Mobile/i.test(navigator.userAgent)
    ? 'Mobile Browser'
    : 'Desktop Browser';
  function send() {
    const t = inputEl.value.trim();
    if (!t && !hasPendingAtt) return;
    ws.send(JSON.stringify({ type: 'send', text: t, client: clientKind }));
    inputEl.value = '';
    inputEl.style.height = '42px';
  }
  imgBtn.onclick = () => imgIn.click();
  imgIn.onchange = () => {
    const files = imgIn.files ? Array.from(imgIn.files) : [];
    if (!files.length) return;
    for (const file of files) {
      const reader = new FileReader();
      reader.onload = () => {
        ws.send(JSON.stringify({ type: 'uploadImage', name: file.name, data: reader.result }));
      };
      reader.readAsDataURL(file);
    }
    imgIn.value = '';
  };
  sendBtn.onclick = send;
  stopBtn.onclick = () => ws.send(JSON.stringify({ type: 'stop' }));
  newBtn.onclick = () => ws.send(JSON.stringify({ type: 'newChat' }));
  inputEl.addEventListener('input', () => {
    inputEl.style.height = '42px';
    if (inputEl.value.length > 0) {
      inputEl.style.height = Math.min(Math.max(inputEl.scrollHeight, 42), 120) + 'px';
    }
  });
  inputEl.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && !e.shiftKey) {
      e.preventDefault();
      send();
    }
  });
</script>
</body>
</html>''';
}
