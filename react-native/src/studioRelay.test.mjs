import assert from 'node:assert/strict';
import test from 'node:test';
import {
  MobileStudioRelayClient,
  parseStudioDeepLink,
  sanitizeMobileSlots,
} from './studioRelay.ts';

test('parseStudioDeepLink validates pairing code and workspaceId', () => {
  const ok = parseStudioDeepLink('cypien://cypien-studio?code=pair_abc123&ws=81');
  assert.deepEqual(ok, { pairingCode: 'pair_abc123', workspaceId: 81 });
  assert.equal(parseStudioDeepLink('myapp://product/123'), null);
  assert.equal(parseStudioDeepLink('cypien://cypien-studio?code=&ws=81'), null);
});

test('sanitizeMobileSlots strips sensitive/password/card slots on-device', () => {
  const safe = sanitizeMobileSlots([
    { slotTag: 'home_banner', screenName: 'Home', rect: { x: 0, y: 10.4, width: 390, height: 120 } },
    { slotTag: 'credit_card_cvv', screenName: 'Checkout', rect: { x: 0, y: 0, width: 100, height: 40 } },
    { slotTag: 'custom_slot', screenName: 'Login', sensitive: true, rect: { x: 0, y: 0, width: 100, height: 40 } },
  ]);
  assert.equal(safe.length, 1);
  assert.equal(safe[0].slotTag, 'home_banner');
  assert.equal(safe[0].rect.y, 10);
});

test('MobileStudioRelayClient pairs via QR deep link, discovers slots, and enforces signed previews', async () => {
  const posted = [];
  let previewCount = 0;
  let cleared = false;

  const client = new MobileStudioRelayClient({
    gatewayBaseUrl: 'https://api.cypien.ai',
    platform: 'ios',
    bundleId: 'com.ebebek.app',
    fetchImpl: async (url, init) => {
      const body = init?.body ? JSON.parse(String(init.body)) : undefined;
      if (String(url).endsWith('/studio-relay/sessions/claim')) {
        return {
          ok: true,
          json: async () => ({ sessionId: 'cccccccccccccccccccccccccccccccc', agentToken: 'mob.tok' }),
        };
      }
      posted.push({ url: String(url), body, auth: init?.headers?.Authorization });
      return { ok: true, json: async () => ({}) };
    },
    onPreview: (items) => { previewCount += items.length; },
    onClearPreview: () => { cleared = true; },
  });

  client.setCurrentScreen('HomeScreen');
  client.screenshotProvider = () => ({
    screenshotDataUrl: 'data:image/jpeg;base64,RNLiveMirrorMock',
    width: 390,
    height: 844,
  });
  client.registerSlot({ slotTag: 'home_banner', screenName: 'HomeScreen', rect: { x: 0, y: 60, width: 390, height: 160 } });
  client.registerSlot({ slotTag: 'user_password_box', screenName: 'HomeScreen', rect: { x: 0, y: 200, width: 200, height: 40 } });

  const paired = await client.pairFromDeepLink('cypien://cypien-studio?code=qr_code_99&ws=81');
  assert.equal(paired?.sessionId, 'cccccccccccccccccccccccccccccccc');

  // Discover slots (PII slot must be excluded)
  await client.handleInboundEnvelope({
    v: 2,
    id: 'd1',
    sessionId: 'cccccccccccccccccccccccccccccccc',
    ts: Date.now(),
    from: 'dashboard',
    method: 'stage.discover',
  });
  assert.equal(posted.length, 1);
  assert.equal(posted[0].body.params.items.length, 1);
  assert.equal(posted[0].body.params.items[0].id, 'home_banner');
  assert.equal(posted[0].body.params.screenshotDataUrl, 'data:image/jpeg;base64,RNLiveMirrorMock');
  assert.deepEqual(posted[0].body.params.viewport, { width: 390, height: 844 });

  await client.sendLiveSnapshot();
  assert.equal(posted.length, 2);
  assert.equal(posted[1].body.method, 'stage.navigated');
  assert.equal(posted[1].body.params.items.length, 1);
  assert.equal(posted[1].body.params.screenshotDataUrl, 'data:image/jpeg;base64,RNLiveMirrorMock');

  // Unsigned preview.apply MUST be rejected
  const unsignedOk = await client.handleInboundEnvelope({
    v: 2,
    id: 'p1',
    sessionId: 'cccccccccccccccccccccccccccccccc',
    ts: Date.now(),
    from: 'dashboard',
    method: 'preview.apply',
    params: { items: [{ kind: 'banner' }] },
  });
  assert.equal(unsignedOk, false);
  assert.equal(previewCount, 0);

  // Signed preview.apply MUST succeed
  const signedOk = await client.handleInboundEnvelope({
    v: 2,
    id: 'p2',
    sessionId: 'cccccccccccccccccccccccccccccccc',
    ts: Date.now(),
    from: 'dashboard',
    method: 'preview.apply',
    sig: 'signed-jws',
    params: { items: [{ kind: 'banner' }] },
  });
  assert.equal(signedOk, true);
  assert.equal(previewCount, 1);

  await client.handleInboundEnvelope({
    v: 2,
    id: 'c1',
    sessionId: 'cccccccccccccccccccccccccccccccc',
    ts: Date.now(),
    from: 'dashboard',
    method: 'session.closed',
  });
  assert.equal(cleared, true);
});

test('MobileStudioRelayClient retries transient network error on claim and never retries HTTP 4xx', async () => {
  let attempts = 0;
  const client = new MobileStudioRelayClient({
    gatewayBaseUrl: 'https://api.cypien.ai',
    platform: 'react-native',
    bundleId: 'com.ebebek.app',
    fetchImpl: async () => {
      attempts += 1;
      if (attempts === 1) {
        throw new TypeError('Network request failed');
      }
      return {
        ok: true,
        json: async () => ({ sessionId: 'sess_retry_rn', agentToken: 'tok_rn' }),
      };
    },
  });

  const paired = await client.pairFromDeepLink('cypien://cypien-studio?code=qr_retry&ws=81');
  assert.equal(paired?.sessionId, 'sess_retry_rn');
  assert.equal(attempts, 2);

  let http400Attempts = 0;
  const failingClient = new MobileStudioRelayClient({
    gatewayBaseUrl: 'https://api.cypien.ai',
    platform: 'react-native',
    bundleId: 'com.ebebek.app',
    fetchImpl: async () => {
      http400Attempts += 1;
      return { ok: false, status: 400, json: async () => ({}) };
    },
  });
  const failed = await failingClient.pairFromDeepLink('cypien://cypien-studio?code=expired&ws=81');
  assert.equal(failed, null);
  assert.equal(http400Attempts, 1);
});
