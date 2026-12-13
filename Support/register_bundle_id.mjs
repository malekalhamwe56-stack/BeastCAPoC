// Registers an explicit bundle ID through the App Store Connect API, if it is missing.
// App Store Connect only offers registered IDs in "New App", and automatic signing
// used the wildcard profile, so archiving never registered this one.
import { createPrivateKey, sign } from 'node:crypto';

const [identifier, name] = process.argv.slice(2);
const { ASC_KEY_P8, ASC_ISSUER_ID, KEY_ID } = process.env;
if (!identifier || !name || !ASC_KEY_P8 || !ASC_ISSUER_ID || !KEY_ID) {
  console.error('usage: register_bundle_id.mjs <identifier> <name>, with ASC_KEY_P8, ASC_ISSUER_ID, KEY_ID set');
  process.exit(2);
}

const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url');
const now = Math.floor(Date.now() / 1000);
const unsigned = `${encode({ alg: 'ES256', kid: KEY_ID, typ: 'JWT' })}.` +
  encode({ iss: ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' });
const signature = sign('sha256', Buffer.from(unsigned),
  { key: createPrivateKey(ASC_KEY_P8), dsaEncoding: 'ieee-p1363' }).toString('base64url');

async function api(path, body) {
  const response = await fetch(`https://api.appstoreconnect.apple.com/v1/${path}`, {
    method: body ? 'POST' : 'GET',
    headers: { Authorization: `Bearer ${unsigned}.${signature}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await response.json();
  if (!response.ok) {
    const details = (json.errors ?? []).map((e) => e.detail ?? e.title).join('; ');
    throw new Error(`App Store Connect answered ${response.status}: ${details}`);
  }
  return json;
}

// The filter also returns longer IDs that contain this one, so compare exactly.
const found = await api(`bundleIds?filter[identifier]=${encodeURIComponent(identifier)}&limit=200`);
if (found.data.some((item) => item.attributes.identifier === identifier)) {
  console.log(`Bundle ID ${identifier} is already registered.`);
} else {
  await api('bundleIds', { data: { type: 'bundleIds', attributes: { identifier, name, platform: 'IOS' } } });
  console.log(`Registered bundle ID ${identifier} as "${name}".`);
}
