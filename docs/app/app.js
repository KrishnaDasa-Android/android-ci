'use strict';

const API = 'https://api.github.com';
const WORKFLOW = 'build-apk.yml';
const STORE = 'builds.accounts'; // [{login, token}]
const STATE = 'builds.state'; // ties GitHub's reply to the login this device started
const RELAY = document.querySelector('meta[name=relay]').content.replace(/\/$/, '');

const $ = (id) => document.getElementById(id);

// Text always goes in as text nodes, so names from GitHub are never read as HTML.
function el(tag, props = {}, ...children) {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter(Boolean));
  return node;
}

const loadAccounts = () => {
  try { return JSON.parse(localStorage.getItem(STORE)) || []; } catch { return []; }
};
const saveAccounts = (list) => localStorage.setItem(STORE, JSON.stringify(list));

async function gh(token, path, options = {}) {
  const res = await fetch(API + path, {
    ...options,
    cache: 'no-store',
    headers: {
      Accept: 'application/vnd.github+json',
      Authorization: `Bearer ${token}`,
      'X-GitHub-Api-Version': '2022-11-28',
    },
  });
  if (!res.ok) {
    const body = await res.json().catch(() => ({}));
    throw Object.assign(new Error(body.message || `GitHub answered ${res.status}`), { status: res.status });
  }
  return res.status === 204 ? null : res.json().catch(() => null);
}

async function allRepos(token) {
  const repos = [];
  for (let page = 1; ; page++) {
    const batch = await gh(token, `/user/repos?per_page=100&sort=pushed&page=${page}`);
    repos.push(...batch);
    if (batch.length < 100) return repos;
  }
}

// Only repos with the shared build workflow are projects.
async function findProjects(accounts) {
  const seen = new Map();
  const errors = [];
  for (const { login, token } of accounts) {
    try {
      for (const repo of await allRepos(token)) {
        if (repo.archived) continue;
        if (!seen.has(repo.full_name)) seen.set(repo.full_name, []);
        seen.get(repo.full_name).push({ repo, token });
      }
    } catch (e) {
      errors.push(`${login}: ${e.status === 401 ? 'the sign-in expired or was revoked. Sign out under Accounts and log in again.' : e.message}`);
    }
  }

  const candidates = [...seen.values()];
  const projects = [];
  for (let i = 0; i < candidates.length; i += 8) {
    await Promise.all(candidates.slice(i, i + 8).map(async (entries) => {
      // Two sign-ins can list the same public repo; use the first that can read its workflows.
      for (const { repo, token } of entries) {
        try {
          await gh(token, `/repos/${repo.full_name}/actions/workflows/${WORKFLOW}`);
          projects.push({ repo, token });
          return;
        } catch (e) {
          if (e.status !== 404 && e.status !== 403) errors.push(`${repo.full_name}: ${e.message}`);
        }
      }
    }));
  }
  projects.sort((a, b) => (b.repo.pushed_at || '').localeCompare(a.repo.pushed_at || ''));
  return { projects, errors };
}

const when = (iso) => new Date(iso).toLocaleString(undefined, { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' });
const megabytes = (bytes) => `${(bytes / 1048576).toFixed(1)} MB`;

function releaseItem(release) {
  const links = release.assets
    .filter((a) => a.name.endsWith('.apk'))
    .map((a) => el('a', { className: 'apk', href: a.browser_download_url }, `⬇ ${a.name} (${megabytes(a.size)})`));
  return el('li', {},
    el('a', { href: release.html_url, target: '_blank', rel: 'noopener', textContent: release.name || release.tag_name }),
    el('small', { textContent: when(release.published_at || release.created_at) }),
    ...links);
}

function projectCard({ repo, token }) {
  const base = `/repos/${repo.full_name}`;
  const branch = el('select', { ariaLabel: `Branch of ${repo.name}` }, el('option', { textContent: repo.default_branch }));
  const build = el('button', { textContent: 'Build APK' });
  const run = el('p', { className: 'run' });
  const releases = el('ul', { className: 'releases' });
  let timer;
  let waitingFor = null; // ID of the newest run before Build was tapped

  async function loadReleases() {
    const list = await gh(token, `${base}/releases?per_page=10`);
    releases.replaceChildren(...list.filter((r) => !r.draft).map(releaseItem));
    if (!releases.children.length) releases.append(el('li', { textContent: 'No releases yet.' }));
  }

  async function latestRun() {
    const { workflow_runs: runs } = await gh(token, `${base}/actions/workflows/${WORKFLOW}/runs?per_page=10`);
    // A labelled-PR trigger with another label leaves a skipped run that built nothing.
    return runs.find((r) => r.conclusion !== 'skipped');
  }

  function showRun(r) {
    if (!r) return run.replaceChildren();
    const state = r.status !== 'completed' ? (r.status === 'in_progress' ? 'building…' : 'queued…') : r.conclusion;
    run.className = `run ${r.status === 'completed' ? r.conclusion : 'busy'}`;
    run.replaceChildren(
      el('a', { href: r.html_url, target: '_blank', rel: 'noopener', textContent: `${r.head_branch}: ${state}` }),
      el('small', { textContent: when(r.created_at) }));
  }

  // Polls while a run is going, and reloads the releases when it ends.
  async function watch(wasBusy = false) {
    clearTimeout(timer);
    if (!releases.isConnected) return;
    try {
      const r = await latestRun();
      if (waitingFor !== null) {
        if (!r || r.id === waitingFor.id) {
          if (Date.now() < waitingFor.until) { timer = setTimeout(watch, 3000); return; }
          run.textContent = 'Build requested. Tap Refresh in a moment.';
          waitingFor = null;
          build.disabled = false;
          return;
        }
        waitingFor = null;
      }
      showRun(r);
      const busy = !!r && r.status !== 'completed';
      build.disabled = busy && r.head_branch === branch.value; // a second run would cancel the first
      if (busy) timer = setTimeout(() => watch(true), 10000);
      else if (wasBusy) await loadReleases();
    } catch (e) {
      run.textContent = `Can't check the build: ${e.message}`;
      build.disabled = false;
    }
  }

  let branchesLoaded = false;
  async function loadBranches() {
    if (branchesLoaded) return;
    branchesLoaded = true;
    try {
      const list = await gh(token, `${base}/branches?per_page=100`);
      const chosen = branch.value;
      const names = [repo.default_branch, ...list.map((b) => b.name).filter((n) => n !== repo.default_branch)];
      branch.replaceChildren(...names.map((n) => el('option', { textContent: n })));
      branch.value = chosen;
    } catch {
      branchesLoaded = false;
    }
  }
  branch.addEventListener('change', () => watch());

  build.addEventListener('click', async () => {
    build.disabled = true;
    clearTimeout(timer);
    run.className = 'run busy';
    run.textContent = 'Starting…';
    try {
      const before = await latestRun();
      await gh(token, `${base}/actions/workflows/${WORKFLOW}/dispatches`, {
        method: 'POST',
        body: JSON.stringify({ ref: branch.value }),
      });
      waitingFor = { id: before ? before.id : 0, until: Date.now() + 30000 };
      timer = setTimeout(() => watch(true), 3000);
    } catch (e) {
      run.className = 'run failure';
      run.textContent = e.status === 403
        ? 'Not allowed: your GitHub account needs write access to this repo.'
        : `Can't start the build: ${e.message}`;
      build.disabled = false;
    }
  });

  const card = el('article', {},
    el('h2', { textContent: repo.name }),
    el('small', { textContent: repo.owner.login }),
    el('div', { className: 'actions' }, branch, build),
    run,
    releases);
  return {
    card,
    start() {
      loadBranches();
      watch();
      loadReleases().catch((e) => releases.replaceChildren(el('li', { textContent: `Can't load releases: ${e.message}` })));
    },
  };
}

let loading = 0;
async function showProjects() {
  const accounts = loadAccounts();
  if (!accounts.length) return showLogin();
  const turn = ++loading;
  $('login').hidden = true;
  $('account').hidden = $('refresh').hidden = false;
  $('projects').hidden = false;
  $('projects').replaceChildren();
  $('status').textContent = 'Loading projects…';
  const { projects, errors } = await findProjects(accounts);
  if (turn !== loading) return;
  for (const project of projects) {
    const { card, start } = projectCard(project);
    $('projects').append(card);
    start();
  }
  if (!projects.length && !errors.length) errors.push(`No repo with ${WORKFLOW} is visible to this sign-in.`);
  $('status').textContent = errors.join('\n');
}

// Web login: the relay sends the browser to GitHub, which sends it back here with a one-time code.
function startLogin() {
  const state = crypto.randomUUID();
  localStorage.setItem(STATE, state);
  location.assign(`${RELAY}/login?${new URLSearchParams({ state })}`);
}

async function finishLogin(reply) {
  const expected = localStorage.getItem(STATE);
  localStorage.removeItem(STATE);
  history.replaceState(null, '', location.pathname);
  try {
    if (reply.has('error')) throw new Error(reply.get('error_description') || reply.get('error'));
    if (!expected || reply.get('state') !== expected) throw new Error('This sign-in was not started here. Try again.');
    showLogin();
    $('status').textContent = 'Signing in…';
    const res = await fetch(`${RELAY}/token`, { method: 'POST', body: new URLSearchParams({ code: reply.get('code') }) });
    const answer = await res.json();
    if (!answer.access_token) throw new Error(answer.error_description || answer.error || 'GitHub sent no login.');
    const { login } = await gh(answer.access_token, '/user');
    saveAccounts([...loadAccounts().filter((a) => a.login !== login), { login, token: answer.access_token }]);
    await showProjects();
  } catch (e) {
    showLogin();
    $('status').textContent = `Can't sign in: ${e.message}`;
  }
}

function showLogin() {
  const accounts = loadAccounts();
  loading++;
  $('status').textContent = '';
  $('projects').hidden = true;
  $('projects').replaceChildren();
  $('account').hidden = $('refresh').hidden = true;
  $('login').hidden = false;
  $('close-login').hidden = !accounts.length;
  $('accounts').replaceChildren(...accounts.map(({ login }, i) => {
    const remove = el('button', { className: 'quiet', textContent: 'Sign out' });
    remove.addEventListener('click', () => {
      saveAccounts(loadAccounts().filter((_, j) => j !== i));
      showLogin();
    });
    return el('li', {}, el('span', { textContent: `Signed in: ${login}` }), remove);
  }));
}

$('github-login').addEventListener('click', startLogin);
$('account').addEventListener('click', showLogin);
$('refresh').addEventListener('click', showProjects);
$('close-login').addEventListener('click', showProjects);

if ('serviceWorker' in navigator) navigator.serviceWorker.register('sw.js');
const reply = new URLSearchParams(location.search);
if (reply.has('code') || reply.has('error')) finishLogin(reply);
else showProjects();
