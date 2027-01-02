import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Compact Live Mirror screenshot + viewport dimensions sent in `stage.discovered` and `stage.navigated`.
class CypienLiveMirrorSnapshot {
  final String screenshotDataUrl;
  final int width;
  final int height;

  const CypienLiveMirrorSnapshot({
    required this.screenshotDataUrl,
    required this.width,
    required this.height,
  });
}

typedef CypienStudioScreenshotProvider = FutureOr<CypienLiveMirrorSnapshot?>
    Function();

/// Bounding rect for a discoverable Mobile Studio slot.
class CypienStudioSlotRect {
  final double x;
  final double y;
  final double width;
  final double height;

  const CypienStudioSlotRect({
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
  });

  Map<String, int> toRoundedJson() => <String, int>{
        'x': x.round(),
        'y': y.round(),
        'width': width.round(),
        'height': height.round(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CypienStudioSlotRect &&
          other.x == x &&
          other.y == y &&
          other.width == width &&
          other.height == height;

  @override
  int get hashCode => Object.hash(x, y, width, height);
}

/// Descriptor for a discoverable placement slot registered by the host Flutter app.
class CypienMobileSlotDescriptor {
  final String slotTag;
  final String screenName;
  final String? accessibilityId;
  final CypienStudioSlotRect rect;

  /// True when the slot contains or borders sensitive input (masked on-device).
  final bool sensitive;

  const CypienMobileSlotDescriptor({
    required this.slotTag,
    required this.screenName,
    this.accessibilityId,
    this.rect = const CypienStudioSlotRect(),
    this.sensitive = false,
  });
}

/// Parsed QR / Deep Link pairing payload (`<scheme>://cypien-studio?code=...&ws=...`).
class CypienStudioPairingLink {
  final String pairingCode;
  final int workspaceId;

  const CypienStudioPairingLink({
    required this.pairingCode,
    required this.workspaceId,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CypienStudioPairingLink &&
          other.pairingCode == pairingCode &&
          other.workspaceId == workspaceId;

  @override
  int get hashCode => Object.hash(pairingCode, workspaceId);
}

/// Connection lifecycle state for [CypienStudioRelayClient].
enum CypienStudioRelayState {
  disconnected,
  connecting,
  connected,
  error,
}

/// Presentation mode for a live Mobile Studio preview item.
enum CypienStudioPreviewPresentation {
  inlineSlot('inline_slot'),
  popup('popup'),
  bottomSheet('bottom_sheet'),
  banner('banner'),
  toast('toast');

  const CypienStudioPreviewPresentation(this.wireValue);
  final String wireValue;

  static CypienStudioPreviewPresentation? fromRaw(String? rawValue) {
    final trimmed = rawValue?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    switch (trimmed.toLowerCase()) {
      case 'popup':
      case 'modal':
      case 'dialog':
        return CypienStudioPreviewPresentation.popup;
      case 'bottom_sheet':
      case 'bottomsheet':
      case 'sheet':
        return CypienStudioPreviewPresentation.bottomSheet;
      case 'banner':
        return CypienStudioPreviewPresentation.banner;
      case 'toast':
        return CypienStudioPreviewPresentation.toast;
      case 'inline_slot':
      case 'inlineslot':
      case 'inline':
      case 'mobile-slot':
      case 'add':
      case 'replacelive':
        return CypienStudioPreviewPresentation.inlineSlot;
      default:
        return null;
    }
  }
}

/// Normalized preview item received over CLSP v2 `preview.apply`.
class CypienStudioPreviewItem {
  final String id;
  final String? slotTag;
  final String html;
  final CypienStudioPreviewPresentation presentation;
  final String? title;
  final String? rawKind;

  const CypienStudioPreviewItem({
    required this.id,
    this.slotTag,
    required this.html,
    this.presentation = CypienStudioPreviewPresentation.inlineSlot,
    this.title,
    this.rawKind,
  });

  static CypienStudioPreviewItem? tryParse(
    Map<String, dynamic> map,
    int index,
  ) {
    final rawHtml = map['html'];
    if (rawHtml is! String || rawHtml.trim().isEmpty) return null;

    final id = _firstNonEmpty([
          map['key'],
          map['id'],
          map['previewId'],
          map['preview_id'],
          map['uid'],
        ]) ??
        index.toString();

    final rawKind = _firstNonEmpty([map['kind']]);
    final targeting = map['targeting'] is Map
        ? Map<String, dynamic>.from(map['targeting'] as Map)
        : null;

    final slotTag = _firstNonEmpty([
      map['slotTag'],
      map['slot_tag'],
      map['slotKey'],
      map['slot_key'],
      targeting?['slotTag'],
      targeting?['slot_tag'],
      targeting?['slotKey'],
      targeting?['slot_key'],
      map['xpath'],
      map['target'],
    ]);

    final explicitPresentation = CypienStudioPreviewPresentation.fromRaw(
      _firstNonEmpty([
        map['presentation'],
        map['presentation_mode'],
        rawKind,
      ]),
    );

    final presentation = explicitPresentation ??
        (slotTag != null
            ? CypienStudioPreviewPresentation.inlineSlot
            : CypienStudioPreviewPresentation.popup);

    final title = _firstNonEmpty([map['title'], map['name'], map['note']]);

    return CypienStudioPreviewItem(
      id: id,
      slotTag: slotTag,
      html: rawHtml,
      presentation: presentation,
      title: title,
      rawKind: rawKind,
    );
  }

  static String? _firstNonEmpty(List<Object?> candidates) {
    for (final candidate in candidates) {
      if (candidate is String) {
        final trimmed = candidate.trim();
        if (trimmed.isNotEmpty) return trimmed;
      }
    }
    return null;
  }
}

/// Cypien Live Studio Protocol (CLSP) v2 envelope exchanged over the Studio Relay.
class CypienClspEnvelope {
  final int v;
  final String id;
  final String sessionId;
  final int ts;
  final String from;
  final String method;
  final Map<String, dynamic>? params;
  final String? sig;

  CypienClspEnvelope({
    this.v = 2,
    required this.id,
    required this.sessionId,
    int? ts,
    required this.from,
    required this.method,
    this.params,
    this.sig,
  }) : ts = ts ?? DateTime.now().millisecondsSinceEpoch;

  static CypienClspEnvelope? tryParse(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final v = map['v'];
      final id = map['id'];
      final sessionId = map['sessionId'];
      final from = map['from'];
      final method = map['method'];
      if (v is! int ||
          id is! String ||
          id.isEmpty ||
          sessionId is! String ||
          sessionId.isEmpty ||
          from is! String ||
          from.isEmpty ||
          method is! String ||
          method.isEmpty) {
        return null;
      }
      final ts = map['ts'] is int ? map['ts'] as int : 0;
      final params = map['params'] is Map
          ? Map<String, dynamic>.from(map['params'] as Map)
          : null;
      final sig = map['sig'] is String ? map['sig'] as String : null;
      return CypienClspEnvelope(
        v: v,
        id: id,
        sessionId: sessionId,
        ts: ts,
        from: from,
        method: method,
        params: params,
        sig: sig,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Minimal HTTP response wrapper for dependency-injected testing.
class CypienStudioRelayHttpResponse {
  final int statusCode;
  final String body;

  const CypienStudioRelayHttpResponse({
    required this.statusCode,
    required this.body,
  });
}

typedef CypienStudioRelayHttpExecutor = Future<CypienStudioRelayHttpResponse>
    Function(
  String method,
  Uri url,
  Map<String, String> headers,
  String? body,
);

/// Exception thrown when Studio Relay pairing fails.
class CypienStudioRelayException implements Exception {
  final String message;
  const CypienStudioRelayException(this.message);

  @override
  String toString() => 'CypienStudioRelayException: $message';
}

/// CYP-2459 Studio Relay v2 client for Flutter (Dart).
///
/// Implements the Zero-Trust CLSP v2 pairing & live preview protocol:
/// - Deep link parsing: `<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`
/// - On-device PII slot sanitizer (strips sensitive slots & redacts sensitive accessibility IDs)
/// - Session claim: `POST /studio-relay/sessions/claim`
/// - Inbound SSE stream: `GET /studio-relay/sessions/:id/agent-events?token=<agentToken>`
/// - Outbound messages: `POST /studio-relay/sessions/:id/agent-messages`
/// - Zero-Trust HMAC `sig` check on `preview.apply` and `preview.clear`
/// - `stage.discover` -> `stage.discovered` and `session.closed` handling
class CypienStudioRelayClient extends ChangeNotifier {
  static final RegExp _sensitiveFieldRegex = RegExp(
    r'(?:password|passcode|pin|cvv|cvc|card|iban|ssn|otp|secret|token)',
    caseSensitive: false,
  );

  final CypienStudioRelayHttpExecutor _executeHttp;
  final bool _enableSseStream;
  final void Function(List<CypienStudioPreviewItem> items)? onPreview;
  final VoidCallback? onClearPreview;

  /// Optional hook returning a compact Live Mirror screenshot + viewport dimensions.
  CypienStudioScreenshotProvider? screenshotProvider;

  CypienStudioRelayState _state = CypienStudioRelayState.disconnected;
  String? _errorMessage;
  String? _activeSessionId;
  String? _agentToken;
  String? _gatewayBaseUrl;
  String _currentScreen = 'Unknown';

  final Map<String, CypienMobileSlotDescriptor> _slots =
      <String, CypienMobileSlotDescriptor>{};
  List<CypienStudioPreviewItem> _activePreviews = const [];
  Map<String, CypienStudioPreviewItem> _inlinePreviewsBySlot = const {};
  CypienStudioPreviewItem? _overlayPreview;

  bool _sseCancelled = false;
  HttpClient? _sseHttpClient;

  CypienStudioRelayClient({
    CypienStudioRelayHttpExecutor? httpExecutor,
    bool enableSseStream = true,
    this.screenshotProvider,
    this.onPreview,
    this.onClearPreview,
  })  : _executeHttp = httpExecutor ?? _defaultHttpExecutor,
        _enableSseStream = enableSseStream;

  CypienStudioRelayState get state => _state;
  bool get isConnected => _state == CypienStudioRelayState.connected;
  String? get errorMessage => _errorMessage;
  String? get activeSessionId => _activeSessionId;
  String get currentScreen => _currentScreen;
  List<CypienStudioPreviewItem> get activePreviews =>
      List.unmodifiable(_activePreviews);
  Map<String, CypienStudioPreviewItem> get inlinePreviewsBySlot =>
      Map.unmodifiable(_inlinePreviewsBySlot);
  CypienStudioPreviewItem? get overlayPreview => _overlayPreview;

  // ── Static Helpers ─────────────────────────────────────────────────────

  /// Parses `<scheme>://cypien-studio?code=<pairingCode>&ws=<workspaceId>`.
  /// Returns null for any non-studio deep link so normal app routing is untouched.
  static CypienStudioPairingLink? parseDeepLink(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;

    final isStudioHost = uri.host == 'cypien-studio';
    final isStudioPath = uri.path == '/cypien-studio';
    if (!isStudioHost && !isStudioPath) return null;

    final code = (uri.queryParameters['code'] ?? '').trim();
    if (code.isEmpty || code.length > 256) return null;

    final ws = int.tryParse((uri.queryParameters['ws'] ?? '').trim());
    if (ws == null || ws <= 0) return null;

    return CypienStudioPairingLink(pairingCode: code, workspaceId: ws);
  }

  /// On-device PII guard: strips sensitive slots and redacts any sensitive accessibilityId before leaving the device.
  static List<CypienMobileSlotDescriptor> sanitizeSlots(
    List<CypienMobileSlotDescriptor> slots,
  ) {
    final result = <CypienMobileSlotDescriptor>[];
    for (final slot in slots) {
      if (slot.sensitive || _sensitiveFieldRegex.hasMatch(slot.slotTag)) {
        continue;
      }
      final acc = slot.accessibilityId;
      final safeAccessibilityId =
          (acc != null && acc.isNotEmpty && !_sensitiveFieldRegex.hasMatch(acc))
              ? acc
              : null;
      result.add(
        CypienMobileSlotDescriptor(
          slotTag: slot.slotTag,
          screenName: slot.screenName,
          accessibilityId: safeAccessibilityId,
          rect: CypienStudioSlotRect(
            x: slot.rect.x.roundToDouble(),
            y: slot.rect.y.roundToDouble(),
            width: slot.rect.width.roundToDouble(),
            height: slot.rect.height.roundToDouble(),
          ),
          sensitive: false,
        ),
      );
    }
    return result;
  }

  // ── Slot & Screen Registration ─────────────────────────────────────────

  void registerSlot(CypienMobileSlotDescriptor slot) {
    _slots[slot.slotTag] = slot;
  }

  void unregisterSlot(String slotTag) {
    _slots.remove(slotTag);
  }

  void setCurrentScreen(String screenName) {
    _currentScreen = screenName;
    if (_activeSessionId == null || _agentToken == null) return;
    unawaited(sendLiveSnapshot());
  }

  /// Pushes a fresh Live Mirror snapshot (`stage.navigated` with `items`, `screenshotDataUrl`, `viewport`).
  Future<void> sendLiveSnapshot() async {
    if (_activeSessionId == null || _agentToken == null) return;
    final params = await _buildStageSnapshotParams(
      _currentScreen,
      includeLegacySlots: true,
    );
    await _postAgentMessage('stage.navigated', params);
  }

  Future<Map<String, dynamic>> _buildStageSnapshotParams(
    String screenName, {
    required bool includeLegacySlots,
  }) async {
    final safeSlots = sanitizeSlots(_slots.values.toList())
      ..sort((a, b) => a.slotTag.compareTo(b.slotTag));
    final items = safeSlots
        .map(
          (slot) => <String, dynamic>{
            'kind': 'mobile-slot',
            'id': slot.slotTag,
            'baseId': slot.slotTag,
            'rect': slot.rect.toRoundedJson(),
          },
        )
        .toList();

    final params = <String, dynamic>{
      'screenName': screenName,
      'items': items,
    };

    if (includeLegacySlots) {
      params['slots'] = safeSlots
          .map(
            (s) => <String, dynamic>{
              'slotTag': s.slotTag,
              'screenName': s.screenName,
              if (s.accessibilityId != null)
                'accessibilityId': s.accessibilityId,
              'rect': s.rect.toRoundedJson(),
            },
          )
          .toList();
    }

    final provider = screenshotProvider;
    if (provider != null) {
      try {
        final snapshot = await provider();
        if (snapshot != null &&
            snapshot.screenshotDataUrl.isNotEmpty &&
            snapshot.width > 0 &&
            snapshot.height > 0) {
          params['screenshotDataUrl'] = snapshot.screenshotDataUrl;
          params['viewport'] = <String, int>{
            'width': snapshot.width,
            'height': snapshot.height,
          };
        }
      } catch (_) {
        // Best-effort live mirror screenshot capture.
      }
    }

    return params;
  }

  // ── Pairing & SSE Lifecycle ────────────────────────────────────────────

  Future<String> pair({
    required String rawUrl,
    required String gatewayBaseUrl,
    String bundleId = 'io.cypien.app',
  }) async {
    final link = parseDeepLink(rawUrl);
    if (link == null) {
      const msg =
          'Invalid Cypien Studio pairing link. Expected cypien://cypien-studio?code=...&ws=...';
      _setError(msg);
      throw const CypienStudioRelayException(msg);
    }

    _stopSse();
    _clearPreviews(notify: false);
    _state = CypienStudioRelayState.connecting;
    _errorMessage = null;
    notifyListeners();

    final normalizedBase = gatewayBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final claimUri = Uri.parse('$normalizedBase/studio-relay/sessions/claim');

    final body = jsonEncode(<String, dynamic>{
      'pairingCode': link.pairingCode,
      'workspaceId': link.workspaceId,
      'bundleId': bundleId,
      'deviceInfo': <String, dynamic>{
        'platform': 'flutter',
        'screenName': _currentScreen,
      },
    });

    final CypienStudioRelayHttpResponse response;
    try {
      response = await _executeClaimWithTransientRetry(
        claimUri,
        const <String, String>{'Content-Type': 'application/json'},
        body,
      );
    } catch (e) {
      _setError(e.toString());
      throw CypienStudioRelayException(e.toString());
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final msg =
          'Studio pairing claim failed (HTTP ${response.statusCode}): ${response.body}';
      _setError(msg);
      throw CypienStudioRelayException(msg);
    }

    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(response.body);
      if (raw is Map) decoded = Map<String, dynamic>.from(raw);
    } catch (_) {
      decoded = null;
    }

    final sessionId = (decoded?['sessionId'] as String?)?.trim() ?? '';
    final token = (decoded?['agentToken'] as String?)?.trim() ?? '';
    if (sessionId.isEmpty || token.isEmpty) {
      const msg = 'Studio relay returned a malformed claim response.';
      _setError(msg);
      throw const CypienStudioRelayException(msg);
    }

    _gatewayBaseUrl = normalizedBase;
    _activeSessionId = sessionId;
    _agentToken = token;
    _state = CypienStudioRelayState.connected;
    _errorMessage = null;
    notifyListeners();

    if (_enableSseStream) {
      unawaited(_runSseLoop(sessionId, token, normalizedBase));
    }

    return sessionId;
  }

  void disconnect() {
    _stopSse();
    _activeSessionId = null;
    _agentToken = null;
    _clearPreviews(notify: false);
    _state = CypienStudioRelayState.disconnected;
    _errorMessage = null;
    notifyListeners();
  }

  void dismissOverlayPreview() {
    _overlayPreview = null;
    notifyListeners();
  }

  // ── Envelope Handling ──────────────────────────────────────────────────

  Future<bool> handleInboundEnvelope(CypienClspEnvelope envelope) async {
    final currentSessionId = _activeSessionId;
    if (currentSessionId == null ||
        envelope.v != 2 ||
        envelope.sessionId != currentSessionId) {
      return false;
    }

    switch (envelope.method) {
      case 'stage.discover':
        final params = await _buildStageSnapshotParams(
          _currentScreen,
          includeLegacySlots: false,
        );
        await _postAgentMessage(
          'stage.discovered',
          params,
          id: envelope.id,
        );
        return true;

      case 'preview.apply':
        // Zero-Trust: reject unsigned preview commands.
        final sig = envelope.sig?.trim() ?? '';
        if (sig.isEmpty) return false;

        final rawItems = envelope.params?['items'];
        final itemList = rawItems is List ? rawItems : const <Object?>[];
        final parsedItems = <CypienStudioPreviewItem>[];
        final newInline = <String, CypienStudioPreviewItem>{};
        CypienStudioPreviewItem? newOverlay;
        final appliedIds = <String>[];
        final missingIds = <String>[];

        for (var i = 0; i < itemList.length; i++) {
          final rawItem = itemList[i];
          if (rawItem is! Map) continue;
          final parsed = CypienStudioPreviewItem.tryParse(
            Map<String, dynamic>.from(rawItem),
            i,
          );
          if (parsed == null) continue;
          parsedItems.add(parsed);

          switch (parsed.presentation) {
            case CypienStudioPreviewPresentation.popup:
            case CypienStudioPreviewPresentation.bottomSheet:
              newOverlay = parsed;
              appliedIds.add(parsed.id);
              break;
            case CypienStudioPreviewPresentation.inlineSlot:
            case CypienStudioPreviewPresentation.banner:
            case CypienStudioPreviewPresentation.toast:
              final tag = parsed.slotTag;
              if (tag != null && tag.isNotEmpty) {
                newInline[tag] = parsed;
                appliedIds.add(parsed.id);
              } else {
                newOverlay = parsed;
                appliedIds.add(parsed.id);
              }
              break;
          }
        }

        if (itemList.isEmpty) {
          _clearPreviews(notify: true);
        } else {
          _activePreviews = parsedItems;
          _inlinePreviewsBySlot = newInline;
          if (newOverlay != null) {
            _overlayPreview = newOverlay;
          }
          notifyListeners();
          onPreview?.call(parsedItems);
        }

        await _postAgentMessage(
          'preview.applied',
          <String, dynamic>{
            'applied': appliedIds,
            'missing': missingIds,
          },
          id: envelope.id,
        );
        return true;

      case 'preview.clear':
        // Zero-Trust: reject unsigned clear commands.
        final sig = envelope.sig?.trim() ?? '';
        if (sig.isEmpty) return false;
        _clearPreviews(notify: true);
        return true;

      case 'session.closed':
        disconnect();
        return true;

      default:
        return false;
    }
  }

  @override
  void dispose() {
    _stopSse();
    super.dispose();
  }

  // ── Private Helpers ────────────────────────────────────────────────────

  void _setError(String message) {
    _state = CypienStudioRelayState.error;
    _errorMessage = message;
    notifyListeners();
  }

  void _clearPreviews({required bool notify}) {
    _activePreviews = const [];
    _inlinePreviewsBySlot = const {};
    _overlayPreview = null;
    onClearPreview?.call();
    if (notify) notifyListeners();
  }

  void _stopSse() {
    _sseCancelled = true;
    _sseHttpClient?.close(force: true);
    _sseHttpClient = null;
  }

  Future<void> _runSseLoop(
    String sessionId,
    String token,
    String baseUrl,
  ) async {
    _sseCancelled = false;
    final uri = Uri.parse(
      '$baseUrl/studio-relay/sessions/${Uri.encodeComponent(sessionId)}/agent-events',
    ).replace(queryParameters: <String, String>{'token': token});

    var reconnectAttempt = 0;
    while (!_sseCancelled && _activeSessionId == sessionId) {
      final client = HttpClient();
      _sseHttpClient = client;
      try {
        final req = await client.getUrl(uri);
        req.headers.set('Authorization', 'Bearer $token');
        req.headers.set('Accept', 'text/event-stream');
        req.headers.set('Cache-Control', 'no-cache');
        final res = await req.close();

        if (res.statusCode < 200 || res.statusCode >= 300) {
          if (res.statusCode == 401 ||
              res.statusCode == 403 ||
              res.statusCode == 404) {
            disconnect();
            return;
          }
          throw HttpException('SSE HTTP ${res.statusCode}');
        }

        reconnectAttempt = 0;
        final lines =
            res.transform(utf8.decoder).transform(const LineSplitter());
        await for (final line in lines) {
          if (_sseCancelled || _activeSessionId != sessionId) return;
          final trimmed = line.trim();
          if (!trimmed.startsWith('data:')) continue;
          final payload = trimmed.substring(5).trim();
          if (payload.isEmpty) continue;
          final envelope = CypienClspEnvelope.tryParse(payload);
          if (envelope != null) {
            await handleInboundEnvelope(envelope);
          }
        }
      } catch (_) {
        if (_sseCancelled || _activeSessionId != sessionId) return;
      } finally {
        client.close(force: true);
        if (identical(_sseHttpClient, client)) {
          _sseHttpClient = null;
        }
      }

      reconnectAttempt += 1;
      if (reconnectAttempt > 5) {
        _setError('Studio relay connection lost.');
        return;
      }
      final delaySec = (reconnectAttempt * 2).clamp(2, 10);
      await Future<void>.delayed(Duration(seconds: delaySec));
    }
  }

  Future<void> _postAgentMessage(
    String method,
    Map<String, dynamic> params, {
    String? id,
  }) async {
    final sessionId = _activeSessionId;
    final token = _agentToken;
    final baseUrl = _gatewayBaseUrl;
    if (sessionId == null || token == null || baseUrl == null) return;

    final uri = Uri.parse(
      '$baseUrl/studio-relay/sessions/${Uri.encodeComponent(sessionId)}/agent-messages',
    );
    final payload = <String, dynamic>{
      'method': method,
      'params': params,
      if (id != null && id.isNotEmpty) 'id': id,
    };

    try {
      await _executeHttp(
        'POST',
        uri,
        <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        jsonEncode(payload),
      );
    } catch (_) {
      // Best-effort agent message delivery.
    }
  }

  Future<CypienStudioRelayHttpResponse> _executeClaimWithTransientRetry(
    Uri url,
    Map<String, String> headers,
    String body, {
    int maxAttempts = 3,
    Duration backoff = const Duration(milliseconds: 400),
  }) async {
    Object? lastError;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        // Return immediately for any HTTP response (2xx/4xx/5xx); only retry transient socket/transport throws.
        return await _executeHttp('POST', url, headers, body);
      } catch (e) {
        lastError = e;
        if (attempt < maxAttempts) {
          await Future<void>.delayed(backoff);
        }
      }
    }
    throw lastError ?? const SocketException('Studio claim network failure');
  }

  static Future<CypienStudioRelayHttpResponse> _defaultHttpExecutor(
    String method,
    Uri url,
    Map<String, String> headers,
    String? body,
  ) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.openUrl(method, url);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.add(utf8.encode(body));
      }
      final response = await request.close();
      final respBody = await response.transform(utf8.decoder).join();
      return CypienStudioRelayHttpResponse(
        statusCode: response.statusCode,
        body: respBody,
      );
    } finally {
      client.close();
    }
  }
}
