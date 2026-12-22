// Cloudflare Worker for "Log in with GitHub" in the Builds app (docs/app/). Browsers may not call GitHub's device login
// directly, so this passes its two requests on. It needs no client secret and stores and logs nothing.
// Setting: CLIENT_ID = the OAuth app's Client ID (public), with "Enable Device Flow" ticked on the app.

const APP_ORIGIN = 'https://krishnadasa-android.github.io';

export default {
  async fetch(request, env) {
    if (request.headers.get('Origin') !== APP_ORIGIN) return new Response('Not allowed', { status: 403 });
    const headers = { 'Access-Control-Allow-Origin': APP_ORIGIN, 'Cache-Control': 'no-store' };
    const reply = (body, status = 200) => Response.json(body, { status, headers });
    if (request.method !== 'POST') return reply({ error: 'not_found' }, 404);
    if (!env.CLIENT_ID) return reply({ error: 'relay_not_configured' }, 500);

    // The client ID and scope are set here, so the relay can't be used to sign in to anything else.
    const path = new URL(request.url).pathname;
    let url;
    const form = new URLSearchParams({ client_id: env.CLIENT_ID });
    if (path === '/code') {
      url = 'https://github.com/login/device/code';
      form.set('scope', 'repo');
    } else if (path === '/token') {
      url = 'https://github.com/login/oauth/access_token';
      form.set('device_code', new URLSearchParams(await request.text()).get('device_code') || '');
      form.set('grant_type', 'urn:ietf:params:oauth:grant-type:device_code');
    } else {
      return reply({ error: 'not_found' }, 404);
    }

    const res = await fetch(url, { method: 'POST', headers: { Accept: 'application/json', 'User-Agent': 'builds-relay' }, body: form });
    return reply(await res.json().catch(() => ({ error: 'bad_reply_from_github' })), res.status);
  },
};
