import 'dart:convert';

import 'package:cypien_sdk/cypien_sdk.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CypienStudioRelayClient.parseDeepLink', () {
    test('parses valid custom scheme deep link', () {
      final parsed = CypienStudioRelayClient.parseDeepLink(
        'cypien://cypien-studio?code=abc123_XYZ-9&ws=63',
      );
      expect(
        parsed,
        const CypienStudioPairingLink(
          pairingCode: 'abc123_XYZ-9',
          workspaceId: 63,
        ),
      );
    });

    test('parses valid universal-link path fallback', () {
      final parsed = CypienStudioRelayClient.parseDeepLink(
        'https://app.example.com/cypien-studio?code=pair_token&ws=101',
      );
      expect(
        parsed,
        const CypienStudioPairingLink(
          pairingCode: 'pair_token',
          workspaceId: 101,
        ),
      );
    });

    test('rejects non-studio URLs and invalid params', () {
      expect(
        CypienStudioRelayClient.parseDeepLink('cypien://product/123'),
        isNull,
      );
      expect(
        CypienStudioRelayClient.parseDeepLink('cypien://cypien-studio?ws=63'),
        isNull,
      );
      expect(
        CypienStudioRelayClient.parseDeepLink(
          'cypien://cypien-studio?code=abc&ws=0',
        ),
        isNull,
      );
      expect(
        CypienStudioRelayClient.parseDeepLink(
          'cypien://cypien-studio?code=abc&ws=-5',
        ),
        isNull,
      );
      expect(
        CypienStudioRelayClient.parseDeepLink(
          'cypien://cypien-studio?code=abc&ws=notanumber',
        ),
        isNull,
      );
      final tooLongCode = 'a' * 257;
      expect(
        CypienStudioRelayClient.parseDeepLink(
          'cypien://cypien-studio?code=$tooLongCode&ws=63',
        ),
        isNull,
      );
    });
  });

  group('CypienStudioRelayClient.sanitizeSlots', () {
    test('drops sensitive slots and redacts sensitive accessibilityId', () {
      const slots = <CypienMobileSlotDescriptor>[
        CypienMobileSlotDescriptor(
          slotTag: 'hero_banner',
          screenName: 'Home',
          accessibilityId: 'home_hero_container',
          rect: CypienStudioSlotRect(x: 10.4, y: 20.6, width: 375.2, height: 140.8),
          sensitive: false,
        ),
        CypienMobileSlotDescriptor(
          slotTag: 'checkout_card_input',
          screenName: 'Checkout',
          accessibilityId: 'card_field',
          rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
          sensitive: false,
        ),
        CypienMobileSlotDescriptor(
          slotTag: 'user_password_box',
          screenName: 'Login',
          rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
          sensitive: false,
        ),
        CypienMobileSlotDescriptor(
          slotTag: 'custom_flagged_slot',
          screenName: 'Profile',
          rect: CypienStudioSlotRect(x: 0, y: 0, width: 200, height: 40),
          sensitive: true,
        ),
        CypienMobileSlotDescriptor(
          slotTag: 'cart_promo_slot',
          screenName: 'Cart',
          accessibilityId: 'otp_hidden_hint',
          rect: CypienStudioSlotRect(x: 12.1, y: 300.9, width: 350.0, height: 88.0),
          sensitive: false,
        ),
      ];

      final sanitized = CypienStudioRelayClient.sanitizeSlots(slots);
      expect(sanitized.length, 2);

      expect(sanitized[0].slotTag, 'hero_banner');
      expect(sanitized[0].accessibilityId, 'home_hero_container');
      expect(
        sanitized[0].rect,
        const CypienStudioSlotRect(x: 10, y: 21, width: 375, height: 141),
      );

      expect(sanitized[1].slotTag, 'cart_promo_slot');
      expect(sanitized[1].accessibilityId, isNull);
      expect(
        sanitized[1].rect,
        const CypienStudioSlotRect(x: 12, y: 301, width: 350, height: 88),
      );
    });
  });

  group('CypienStudioRelayClient pairing & CLSP v2 envelopes', () {
    test(
      'pairs, handles stage.discover, enforces Zero-Trust sig on preview.apply/clear, and handles session.closed',
      () async {
        final recorded = <({
          String method,
          String path,
          String? auth,
          Map<String, dynamic> body,
        })>[];

        final client = CypienStudioRelayClient(
          httpExecutor: (method, url, headers, body) async {
            final parsedBody = body != null && body.isNotEmpty
                ? Map<String, dynamic>.from(jsonDecode(body) as Map)
                : <String, dynamic>{};
            recorded.add((
              method: method,
              path: url.path,
              auth: headers['Authorization'],
              body: parsedBody,
            ));

            if (url.path.endsWith('/studio-relay/sessions/claim')) {
              return CypienStudioRelayHttpResponse(
                statusCode: 200,
                body: jsonEncode(<String, dynamic>{
                  'sessionId': 'sess_0123456789abcdef0123456789abcdef',
                  'workspaceId': 63,
                  'agentToken': 'tok_secret_123',
                  'expiresInSeconds': 1800,
                }),
              );
            }
            return const CypienStudioRelayHttpResponse(
              statusCode: 200,
              body: '{"ok":true}',
            );
          },
          enableSseStream: false,
        );

        client.setCurrentScreen('Home');
        client.screenshotProvider = () => const CypienLiveMirrorSnapshot(
              screenshotDataUrl: 'data:image/jpeg;base64,FlutterLiveMirrorMock',
              width: 390,
              height: 844,
            );
        client.registerSlot(
          const CypienMobileSlotDescriptor(
            slotTag: 'hero_banner',
            screenName: 'Home',
            rect: CypienStudioSlotRect(x: 0, y: 100, width: 390, height: 140),
          ),
        );
        client.registerSlot(
          const CypienMobileSlotDescriptor(
            slotTag: 'cvv_input',
            screenName: 'Checkout',
            rect: CypienStudioSlotRect(x: 0, y: 200, width: 100, height: 40),
          ),
        );

        final sessionId = await client.pair(
          rawUrl: 'cypien://cypien-studio?code=pair_code_1&ws=63',
          gatewayBaseUrl: 'https://dev-gateway.cypien.ai',
          bundleId: 'io.cypien.testapp',
        );

        expect(sessionId, 'sess_0123456789abcdef0123456789abcdef');
        expect(client.state, CypienStudioRelayState.connected);
        expect(recorded.length, 1);
        expect(recorded[0].path, '/studio-relay/sessions/claim');
        expect(recorded[0].body['pairingCode'], 'pair_code_1');
        expect(recorded[0].body['workspaceId'], 63);
        expect(recorded[0].body['bundleId'], 'io.cypien.testapp');
        expect(
          (recorded[0].body['deviceInfo'] as Map)['platform'],
          'flutter',
        );

        // 1. stage.discover -> posts sanitized stage.discovered
        final discoverHandled = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-discover-1',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'stage.discover',
          ),
        );
        expect(discoverHandled, isTrue);
        expect(recorded.length, 2);
        expect(
          recorded[1].path,
          '/studio-relay/sessions/$sessionId/agent-messages',
        );
        expect(recorded[1].auth, 'Bearer tok_secret_123');
        expect(recorded[1].body['method'], 'stage.discovered');
        expect(recorded[1].body['id'], 'req-discover-1');
        final discoveredParams = recorded[1].body['params'] as Map;
        final discoveredItems = discoveredParams['items'] as List;
        expect(discoveredItems.length, 1);
        expect((discoveredItems.first as Map)['kind'], 'mobile-slot');
        expect((discoveredItems.first as Map)['id'], 'hero_banner');
        expect(
          discoveredParams['screenshotDataUrl'],
          'data:image/jpeg;base64,FlutterLiveMirrorMock',
        );
        expect((discoveredParams['viewport'] as Map)['width'], 390);
        expect((discoveredParams['viewport'] as Map)['height'], 844);

        // 2. preview.apply WITHOUT sig -> REJECTED (Zero-Trust)
        final unsignedApply = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-apply-unsigned',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'preview.apply',
            params: <String, dynamic>{
              'items': <Map<String, dynamic>>[
                {
                  'key': 'p1',
                  'slotTag': 'hero_banner',
                  'html': '<div>Injected</div>',
                },
              ],
            },
            sig: null,
          ),
        );
        expect(unsignedApply, isFalse);
        expect(client.activePreviews, isEmpty);
        expect(recorded.length, 2);

        // 3. preview.apply WITH sig -> APPLIED (inline + popup) and replies preview.applied
        final signedApply = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-apply-signed',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'preview.apply',
            params: <String, dynamic>{
              'items': <Map<String, dynamic>>[
                {
                  'key': 'inline_1',
                  'slotTag': 'hero_banner',
                  'presentation': 'inline_slot',
                  'html': "<div style='color:blue'>Live Hero</div>",
                },
                {
                  'key': 'popup_1',
                  'kind': 'popup',
                  'title': 'Flash Sale',
                  'html': '<div>20% Off</div>',
                },
              ],
            },
            sig: 'hmac_valid_sig_abc',
          ),
        );
        expect(signedApply, isTrue);
        expect(client.activePreviews.length, 2);
        expect(
          client.inlinePreviewsBySlot['hero_banner']?.html,
          "<div style='color:blue'>Live Hero</div>",
        );
        expect(client.overlayPreview?.id, 'popup_1');
        expect(
          client.overlayPreview?.presentation,
          CypienStudioPreviewPresentation.popup,
        );
        expect(recorded.length, 3);
        expect(recorded[2].body['method'], 'preview.applied');
        expect(recorded[2].body['id'], 'req-apply-signed');

        // 4. preview.clear WITHOUT sig -> REJECTED
        final unsignedClear = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-clear-unsigned',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'preview.clear',
            sig: '',
          ),
        );
        expect(unsignedClear, isFalse);
        expect(client.activePreviews.length, 2);

        // 5. preview.clear WITH sig -> CLEARS previews
        final signedClear = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-clear-signed',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'preview.clear',
            sig: 'hmac_valid_sig_clear',
          ),
        );
        expect(signedClear, isTrue);
        expect(client.activePreviews, isEmpty);
        expect(client.inlinePreviewsBySlot, isEmpty);
        expect(client.overlayPreview, isNull);

        // 6. session.closed -> disconnects cleanly
        final closedHandled = await client.handleInboundEnvelope(
          CypienClspEnvelope(
            v: 2,
            id: 'req-close',
            sessionId: sessionId,
            from: 'dashboard',
            method: 'session.closed',
          ),
        );
        expect(closedHandled, isTrue);
        expect(client.state, CypienStudioRelayState.disconnected);
        expect(client.activeSessionId, isNull);
      },
    );

    test(
      'retries transient transport failure on claim and never retries HTTP 4xx',
      () async {
        var attempts = 0;
        final client = CypienStudioRelayClient(
          httpExecutor: (method, url, headers, body) async {
            attempts += 1;
            if (attempts == 1) {
              throw Exception('SocketException: Connection reset after resume');
            }
            return CypienStudioRelayHttpResponse(
              statusCode: 200,
              body: jsonEncode(<String, dynamic>{
                'sessionId': 'sess_retry_ok',
                'workspaceId': 63,
                'agentToken': 'tok_retry',
                'expiresInSeconds': 1800,
              }),
            );
          },
          enableSseStream: false,
        );

        final sid = await client.pair(
          rawUrl: 'cypien://cypien-studio?code=code_retry&ws=63',
          gatewayBaseUrl: 'https://dev-gateway.cypien.ai',
        );
        expect(sid, 'sess_retry_ok');
        expect(attempts, 2);

        var http400Attempts = 0;
        final failingClient = CypienStudioRelayClient(
          httpExecutor: (method, url, headers, body) async {
            http400Attempts += 1;
            return const CypienStudioRelayHttpResponse(
              statusCode: 400,
              body: '{"message":"expired"}',
            );
          },
          enableSseStream: false,
        );

        await expectLater(
          () => failingClient.pair(
            rawUrl: 'cypien://cypien-studio?code=expired&ws=63',
            gatewayBaseUrl: 'https://dev-gateway.cypien.ai',
          ),
          throwsA(isA<CypienStudioRelayException>()),
        );
        expect(http400Attempts, 1);
      },
    );
  });
}
