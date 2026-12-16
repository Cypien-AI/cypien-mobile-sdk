import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cypien_sdk/cypien_sdk.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('io.cypien.sdk/methods');
  final List<MethodCall> log = <MethodCall>[];

  setUp(() {
    log.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      log.add(call);
      switch (call.method) {
        case 'getExperimentArm':
          return <String, dynamic>{
            'experimentUid': 'exp-1',
            'experimentKey': 'pdp_cta_test',
            'revisionUid': 'rev-1',
            'armUid': 'arm-v1',
            'armKey': 'variant_a',
            'armName': 'Variant A',
            'isControl': false,
            'bucket': 4200,
            'normalizedBucket': 4200,
            'isPreviewOverride': false,
            'bindings': <Map<String, dynamic>>[
              {
                'uid': 'bind-1',
                'moduleType': 'DYNAMIC_CONTENT',
                'resourceUid': 'res-1',
                'placementKeys': <String>['pdp_hero'],
                'sortOrder': 0,
              }
            ],
          };
        case 'fetchRecommendations':
          return <String, dynamic>{
            'slotKey': 'pdp_similar',
            'strategy': 'SIMILAR_PRODUCTS',
            'listingUid': 'list-1',
            'title': 'Similar Products',
            'cards': <Map<String, dynamic>>[
              {
                'id': 'prod-1',
                'sku': 'SKU-1',
                'name': 'Running Shoes',
                'price': 99.9,
                'currency': 'USD',
                'rank': 1,
              }
            ],
          };
        case 'fetchRecentlyViewed':
          return <Map<String, dynamic>>[
            {
              'id': 'prod-2',
              'sku': 'SKU-2',
              'name': 'Trail Jacket',
              'rank': 1,
            }
          ];
        case 'getWebViewBridgeContext':
          return <String, dynamic>{
            'protocol': 1,
            'platform': 'webview_ios',
            'anonymousId': 'anon-123',
            'sessionId': 'sess-456',
            'userId': 'user-789',
            'trackingConsent': true,
            'appVersion': '2.1.0',
            'sdkVersion': '2.0.0',
            'apiKey': 'cyp_test_key',
          };
        default:
          return null;
      }
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('CypienConfig normalizes gatewayUrl to /sdk/v1/collect', () {
    const config = CypienConfig(
      workspaceId: '42',
      apiKey: 'cyp_live_key',
      gatewayUrl: 'https://gateway.cypien.ai/',
      debugMode: true,
      emitInterval: 10,
    );
    final map = config.toMap();
    expect(map['workspaceId'], '42');
    expect(map['apiKey'], 'cyp_live_key');
    expect(map['endpointURL'], 'https://gateway.cypien.ai/sdk/v1/collect');
    expect(map['debugMode'], true);
    expect(map['emitInterval'], 10);
  });

  test('initialize, consent, and screen/event tracking invoke MethodChannel',
      () async {
    await Cypien.initialize(
      const CypienConfig(workspaceId: '42', apiKey: 'cyp_live_key'),
    );
    await Cypien.setTrackingConsent(true);
    await Cypien.setLocationConsent(false);
    await Cypien.trackScreen('ProductDetail', path: '/products/SKU-1');
    await Cypien.track('cta_clicked', params: {'cta': 'buy_now'});

    expect(log.map((c) => c.method), [
      'initialize',
      'setTrackingConsent',
      'setLocationConsent',
      'trackScreen',
      'track',
    ]);
    expect(log[1].arguments, {'granted': true});
    expect(log[2].arguments, {'granted': false});
    expect(log[3].arguments, {
      'screenName': 'ProductDetail',
      'path': '/products/SKU-1',
    });
  });

  test('experiments getArm and trackExposure round-trip cleanly', () async {
    final arm = await Cypien.experiments.getArm('pdp_cta_test');
    expect(arm, isNotNull);
    expect(arm!.armKey, 'variant_a');
    expect(arm.isControl, isFalse);
    expect(arm.bindings.length, 1);
    expect(arm.bindings.first.placementKeys, ['pdp_hero']);

    await Cypien.experiments.trackExposure(
      'pdp_cta_test',
      placementKey: 'pdp_hero',
    );
    expect(log.last.method, 'trackExperimentExposure');
    expect(log.last.arguments['experimentKey'], 'pdp_cta_test');
    expect(log.last.arguments['placementKey'], 'pdp_hero');
  });

  test('recommendations fetch, recently viewed, impression, and click work',
      () async {
    final result = await Cypien.recommendations.fetch(
      'pdp_similar',
      sku: 'SKU-0',
      limit: 5,
    );
    expect(result.slotKey, 'pdp_similar');
    expect(result.cards.length, 1);
    expect(result.cards.first.sku, 'SKU-1');

    final recent = await Cypien.recommendations.fetchRecentlyViewed(limit: 4);
    expect(recent.length, 1);
    expect(recent.first.name, 'Trail Jacket');

    await Cypien.recommendations.trackImpression('pdp_similar', result.cards);
    await Cypien.recommendations
        .trackClick('pdp_similar', result.cards.first, rank: 1);

    expect(log.map((c) => c.method), [
      'fetchRecommendations',
      'fetchRecentlyViewed',
      'trackRecommendationImpression',
      'trackRecommendationClick',
    ]);
  });

  test('WebViewBridge context, injectedJS, and handleMessage work', () async {
    final ctx = await Cypien.getWebViewBridgeContext();
    expect(ctx.platform, 'webview_ios');
    expect(ctx.anonymousId, 'anon-123');
    expect(ctx.trackingConsent, isTrue);

    final js = CypienWebViewBridge.injectedJS(ctx);
    expect(js, contains('window.__cypienNativeBridge=Object.freeze('));
    expect(js, contains('"anonymousId":"anon-123"'));
    expect(js, contains('"trackingConsent":true'));

    final handled = await CypienWebViewBridge.handleMessage(
      jsonEncode({'type': 'setTrackingConsent', 'granted': false}),
    );
    expect(handled, isTrue);
    expect(log.last.method, 'setTrackingConsent');
    expect(log.last.arguments, {'granted': false});
  });
}
