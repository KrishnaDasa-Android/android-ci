// Cloudflare Worker for "Log in with GitHub" in the Builds app (docs/app/). GitHub only finishes a web login for someone
// holding the app's client secret, which can't be in a web page, so it lives here. It stores and logs nothing.
// Settings: CLIENT_ID = the OAuth app's Client ID (public). CLIENT_SECRET = a client secret of that app, added as type
// "Secret". The OAuth app's callback URL must be APP_URL.

const APP_ORIGIN = 'https://krishnadasa-android.github.io';
const APP_URL = `${APP_ORIGIN}/ci/app/`;

export default {
  async fetch(request, env) {
    if (!env.CLIENT_ID || !env.CLIENT_SECRET) return new Response('CLIENT_ID or CLIENT_SECRET is not set', { status: 500 });
    const url = new URL(request.url);

    // The browser is sent here, and on to GitHub's sign-in page. GitHub sends it back to APP_URL with a one-time code.
    if (request.method === 'GET' && url.pathname === '/login') {
      const query = new URLSearchParams({
        client_id: env.CLIENT_ID,
        redirect_uri: APP_URL,
        scope: 'repo',
        state: url.searchParams.get('state') || '',
      });
      return Response.redirect(`https://github.com/login/oauth/authorize?${query}`, 302);
    }

    // The app trades that code for its login. Only the app's own pages may ask.
    if (request.headers.get('Origin') !== APP_ORIGIN) return new Response('Not allowed', { status: 403 });
    const headers = { 'Access-Control-Allow-Origin': APP_ORIGIN, 'Cache-Control': 'no-store' };
    const reply = (body, status = 200) => Response.json(body, { status, headers });
    if (request.method !== 'POST' || url.pathname !== '/token') return reply({ error: 'not_found' }, 404);

    const res = await fetch('https://github.com/login/oauth/access_token', {
      method: 'POST',
      headers: { Accept: 'application/json', 'User-Agent': 'builds-relay' },
      body: new URLSearchParams({
        client_id: env.CLIENT_ID,
        client_secret: env.CLIENT_SECRET,
        code: new URLSearchParams(await request.text()).get('code') || '',
        redirect_uri: APP_URL,
      }),
    });
    return reply(await res.json().catch(() => ({ error: 'bad_reply_from_github' })), res.status);
  },
};
