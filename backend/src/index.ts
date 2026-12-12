// HamFilm backend — Cloudflare Worker (REST + D1 + WS lobby)
import { LobbyRoom, type Env } from './lobby';
import {
  signJwt,
  verifyJwt,
  hashPassword,
  verifyPassword,
  ok,
  err,
  json,
  randomCode,
  randomId,
  nowSec,
} from './auth';

export { LobbyRoom };

const CORS: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET,POST,PUT,DELETE,OPTIONS',
  'Access-Control-Allow-Headers':
    'Content-Type,Authorization,X-Device-ID,X-Device-Id,X-User-Email,X-User-ID,X-Retry-Count',
};

function corsed(res: Response): Response {
  const h = new Headers(res.headers);
  for (const [k, v] of Object.entries(CORS)) h.set(k, v);
  return new Response(res.body, { status: res.status, headers: h });
}

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    if (request.method === 'OPTIONS') return corsed(new Response(null, { status: 204 }));
    try {
      const res = await route(request, env, ctx);
      if (res.status === 101 || res.webSocket) return res;
      return corsed(res);
    } catch (e) {
      return corsed(err('خطای داخلی سرور: ' + (e instanceof Error ? e.message : String(e)), 500));
    }
  },
};

async function auth(request: Request, env: Env) {
  const authHeader = request.headers.get('Authorization') || '';
  if (!authHeader.startsWith('Bearer ')) return null;
  const payload = await verifyJwt(authHeader.slice(7), env.JWT_SECRET);
  if (!payload) return null;
  return { userId: payload.sub, email: payload.email, phone: payload.phone };
}

async function route(request: Request, env: Env, _ctx: ExecutionContext): Promise<Response> {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, '') || '/';
  const method = request.method;

  // ---------- WebSocket upgrade → Durable Object ----------
  if (path === '/ws' || path === '/lobby/ws') {
    if (request.headers.get('Upgrade') !== 'websocket') return err('websocket upgrade required', 426);
    const token = url.searchParams.get('token') || '';
    const pre = preParseJwt(token);
    const code = String(pre?.lobby_code || pre?.code || url.searchParams.get('code') || '_gate');
    const id = env.LOBBY.idFromName('lb2:' + code);
    const stub = env.LOBBY.get(id);
    return stub.fetch(request);
  }

  // DO admin endpoints
  if (path.startsWith('/lobby-admin/')) {
    const parts = path.split('/');
    const code = parts[2];
    const action = parts[3] || '';
    const id = env.LOBBY.idFromName('lb2:' + code);
    const stub = env.LOBBY.get(id);
    return stub.fetch(new Request('https://do/' + action));
  }

  // ================= AUTH =================
  if (method === 'POST' && path === '/api/v1/register') {
    const body: any = await request.json().catch(() => ({}));
    const phone = String(body.phone_number || body.phoneNumber || '').replace(/[\s-]/g, '');
    const password = String(body.password || '');
    const name = String(body.name || '').trim() || 'کاربر' + Math.floor(Math.random() * 9000 + 1000);
    if (!/^(\+98|0)?9\d{9}$/.test(phone)) return err('شماره تلفن معتبر نیست. مثال: 09123456789');
    if (password.length < 6) return err('رمز عبور باید حداقل ۶ کاراکتر باشد');

    const norm = phone.startsWith('+98')
      ? '0' + phone.slice(3)
      : phone.startsWith('98')
      ? '0' + phone.slice(2)
      : phone.startsWith('9')
      ? '0' + phone
      : phone;

    const exists = await env.DB.prepare('SELECT id FROM users WHERE phone = ?').bind(norm).first();
    if (exists) return err('این شماره قبلاً ثبت‌نام کرده است');

    const userId = randomId();
    const username = 'user' + norm.slice(-4) + Math.floor(Math.random() * 900 + 100);
    const hash = await hashPassword(password);
    await env.DB.prepare(
      'INSERT INTO users (id, phone, name, username, password_hash, created_at) VALUES (?,?,?,?,?,?)'
    )
      .bind(userId, norm, name, username, hash, nowSec())
      .run();
    await env.DB.prepare('INSERT OR IGNORE INTO user_stats (user_id, total_minutes, updated_at) VALUES (?,?,?)')
      .bind(userId, 0, nowSec())
      .run();

    const token = await signJwt(
      {
        sub: userId,
        real_id: userId,
        phone: norm,
        email: null,
        typ: 'access',
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 24 * 30,
      },
      env.JWT_SECRET
    );
    return ok({ token, user: { id: userId, name, username, phone: norm, email: null } }, 'ثبت‌نام موفقیت‌آمیز بود');
  }

  if (method === 'POST' && path === '/api/v1/login') {
    const body: any = await request.json().catch(() => ({}));
    const rawId = String(body.email || body.phone || body.identity || '').trim().toLowerCase();
    const password = String(body.password || '');
    if (!rawId || !password) return err('لطفاً تمام فیلدها را پر کنید');
    const normPhone = rawId.startsWith('+98') ? '0' + rawId.slice(3) : rawId;
    const user = await env.DB.prepare(
      'SELECT * FROM users WHERE lower(email) = ? OR phone = ? OR lower(username) = ?'
    )
      .bind(rawId, normPhone, rawId)
      .first<any>();
    if (!user || !user.password_hash) return err('مشخصات ورودی اشتباه است');
    if (!(await verifyPassword(password, user.password_hash))) return err('مشخصات ورودی اشتباه است');
    const token = await signJwt(
      {
        sub: user.id,
        real_id: user.id,
        email: user.email,
        phone: user.phone,
        typ: 'access',
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 24 * 30,
      },
      env.JWT_SECRET
    );
    return ok(token, 'ورود موفقیت‌آمیز بود');
  }

  if (method === 'POST' && path === '/api/v1/login/send-otp') {
    const body: any = await request.json().catch(() => ({}));
    const identity = String(body.identity || '').trim().toLowerCase();
    if (!identity) return err('ایمیل یا شماره موبایل را وارد کنید');
    const code = String(Math.floor(100000 + Math.random() * 900000));
    await env.DB.prepare(
      `INSERT INTO otps (identity, code, expires_at, attempts) VALUES (?,?,?,0)
       ON CONFLICT(identity) DO UPDATE SET code=excluded.code, expires_at=excluded.expires_at, attempts=0`
    )
      .bind(identity, code, nowSec() + 120)
      .run();
    const data: Record<string, unknown> = { expires_in: 120 };
    if (env.OTP_DEV_MODE === 'true') data.dev_code = code;
    return ok(data, 'کد تایید ارسال شد');
  }

  if (method === 'POST' && path === '/api/v1/login/verify-otp') {
    const body: any = await request.json().catch(() => ({}));
    const identity = String(body.identity || '').trim().toLowerCase();
    const otp = String(body.otp_code || body.otpCode || '');
    const row = await env.DB.prepare('SELECT * FROM otps WHERE identity = ?').bind(identity).first<any>();
    if (!row || row.expires_at < nowSec()) return err('کد تایید منقضی شده است');
    if (row.code !== otp) return err('کد تایید اشتباه است');
    await env.DB.prepare('DELETE FROM otps WHERE identity = ?').bind(identity).run();

    const normPhone = identity.startsWith('+98') ? '0' + identity.slice(3) : identity;
    let user = await env.DB.prepare('SELECT * FROM users WHERE lower(email) = ? OR phone = ?')
      .bind(identity, normPhone)
      .first<any>();
    if (!user) {
      const isPhone = /^(\+98|0)?9\d{9}$/.test(identity.replace(/[\s-]/g, ''));
      if (!isPhone) return err('کاربری با این مشخصات یافت نشد');
      const norm = identity.startsWith('+98')
        ? '0' + identity.slice(3)
        : identity.startsWith('9')
        ? '0' + identity
        : identity;
      const userId = randomId();
      const username = 'user' + norm.slice(-4) + Math.floor(Math.random() * 900 + 100);
      await env.DB.prepare('INSERT INTO users (id, phone, name, username, created_at) VALUES (?,?,?,?,?)')
        .bind(userId, norm, username, username, nowSec())
        .run();
      await env.DB.prepare('INSERT OR IGNORE INTO user_stats (user_id, total_minutes, updated_at) VALUES (?,?,?)')
        .bind(userId, 0, nowSec())
        .run();
      user = { id: userId, phone: norm, email: null, name: username, username };
    }
    const token = await signJwt(
      {
        sub: user.id,
        real_id: user.id,
        email: user.email,
        phone: user.phone,
        typ: 'access',
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 24 * 30,
      },
      env.JWT_SECRET
    );
    return ok(token, 'ورود موفقیت‌آمیز بود');
  }

  if (method === 'POST' && path === '/api/v1/refresh-token') {
    const body: any = await request.json().catch(() => ({}));
    const old = String(body.token || '');
    const payload = await verifyJwt(old, env.JWT_SECRET);
    if (!payload) return err('توکن نامعتبر است', 401);
    const token = await signJwt(
      {
        sub: payload.sub,
        real_id: payload.real_id,
        email: payload.email,
        phone: payload.phone,
        typ: 'access',
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 24 * 30,
      },
      env.JWT_SECRET
    );
    return ok(token, 'success');
  }

  if (method === 'GET' && path === '/api/v1/user') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const user = await env.DB.prepare(
      'SELECT id, email, phone, name, username, created_at FROM users WHERE id = ?'
    )
      .bind(a.userId)
      .first<any>();
    if (!user) return err('user not found', 404);
    return ok({
      id: user.id,
      name: user.name || '',
      username: user.username || user.phone || '',
      phone: user.phone || '',
      email: user.email || '',
      roles: [{ name: 'user', label: 'کاربر' }],
      createdAt: new Date((user.created_at || 0) * 1000).toISOString(),
    });
  }

  if (method === 'PUT' && path === '/api/v1/user') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const body: any = await request.json().catch(() => ({}));
    const name = String(body.name || '').trim().slice(0, 40);
    if (!name) return err('نام نمی‌تواند خالی باشد');
    await env.DB.prepare('UPDATE users SET name = ? WHERE id = ?').bind(name, a.userId).run();
    return ok({ name }, 'پروفایل بروزرسانی شد');
  }

  if (method === 'POST' && path === '/api/v1/stats/heartbeat') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    await env.DB.prepare(
      `INSERT INTO user_stats (user_id, total_minutes, updated_at) VALUES (?, 1, ?)
       ON CONFLICT(user_id) DO UPDATE SET total_minutes = user_stats.total_minutes + 1, updated_at = excluded.updated_at`
    )
      .bind(a.userId, nowSec())
      .run();
    return ok({ credited: 1 });
  }

  // ================= PLANS =================
  if (method === 'GET' && path === '/api/v1/plans') {
    const rows = await env.DB.prepare('SELECT * FROM plans ORDER BY price ASC').all<any>();
    return ok(rows.results.map(planJson));
  }
  const plansMatch = path.match(/^\/api\/v1\/plans\/([^/]+)$/);
  if (method === 'GET' && plansMatch) {
    const plan = await env.DB.prepare('SELECT * FROM plans WHERE id = ?').bind(plansMatch[1]).first<any>();
    if (!plan) return err('پلن یافت نشد', 404);
    return ok(planJson(plan));
  }
  if (method === 'GET' && path === '/api/v1/user/plan') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const up = await env.DB.prepare(
      `SELECT up.*, p.name, p.users, p.price_formatted, p.features FROM user_plans up JOIN plans p ON p.id = up.plan_id
       WHERE up.user_id = ? AND up.expires_at > ?`
    )
      .bind(a.userId, nowSec())
      .first<any>();
    if (!up) return ok(null, 'no active plan');
    let features: string[] = [];
    try { features = JSON.parse(up.features || '[]'); } catch { /* noop */ }
    return ok({
      id: up.plan_id,
      name: up.name,
      price: 0,
      priceFormatted: up.price_formatted,
      durationDays: Math.max(0, Math.ceil((up.expires_at - nowSec()) / 86400)),
      features,
      type: 'active',
      users: up.max_users,
    });
  }
  if (method === 'POST' && path === '/api/v1/verify-plan') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const up = await env.DB.prepare(
      `SELECT up.*, p.name FROM user_plans up JOIN plans p ON p.id = up.plan_id WHERE up.user_id = ?`
    )
      .bind(a.userId)
      .first<any>();
    if (!up) {
      return ok({
        hasActivePlan: false,
        planName: '',
        status: 'inactive',
        message: 'شما پلن فعالی ندارید',
        daysRemaining: 0,
        expirationDate: '',
        planDetails: null,
      });
    }
    const days = Math.max(0, Math.ceil((up.expires_at - nowSec()) / 86400));
    const active = up.expires_at > nowSec();
    return ok({
      hasActivePlan: active,
      planName: up.name,
      status: active ? 'active' : 'expired',
      message: active ? 'اشتراک فعال است' : 'اشتراک منقضی شده',
      daysRemaining: days,
      expirationDate: new Date(up.expires_at * 1000).toISOString(),
      planDetails: { name: up.name, expiration: up.expires_at, users: up.max_users },
    });
  }
  if (method === 'POST' && path === '/api/v1/plans/purchase') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const body: any = await request.json().catch(() => ({}));
    const planId = String(body.planId || body.plan_id || '');
    const plan = await env.DB.prepare('SELECT * FROM plans WHERE id = ?').bind(planId).first<any>();
    if (!plan) return err('پلن یافت نشد', 404);
    await env.DB.prepare(
      `INSERT INTO user_plans (user_id, plan_id, started_at, expires_at, max_users) VALUES (?,?,?,?,?)
       ON CONFLICT(user_id) DO UPDATE SET plan_id=excluded.plan_id, started_at=excluded.started_at,
       expires_at=MAX(excluded.expires_at, user_plans.expires_at), max_users=excluded.max_users`
    )
      .bind(a.userId, planId, nowSec(), nowSec() + plan.duration_days * 86400, plan.users)
      .run();
    return ok({ purchased: true, planId }, 'اشتراک فعال شد');
  }

  // ================= LOBBY =================
  if (method === 'POST' && path === '/api/v1/lobby/create-token') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const body: any = await request.json().catch(() => ({}));
    const lobbyType = String(body.lobbyType || 'movie') === 'music' ? 'music' : 'movie';
    const code = randomCode(8);
    const lobbyToken = await signJwt(
      {
        sub: a.userId,
        real_id: a.userId,
        email: a.email,
        phone: a.phone,
        typ: 'lobby',
        lobby_code: code,
        lobby_type: lobbyType,
        is_creator: true,
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 12,
      },
      env.JWT_SECRET
    );
    await env.DB.prepare('INSERT INTO lobbies (code, lobby_type, creator_id, created_at, closed) VALUES (?,?,?,?,0)')
      .bind(code, lobbyType, a.userId, nowSec())
      .run();
    return ok({ code, token: lobbyToken, lobbyType, maxUsers: 8, expiration: nowSec() + 43200 }, 'lobby created');
  }

  if (method === 'POST' && path === '/api/v1/lobby/join-token') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const body: any = await request.json().catch(() => ({}));
    const code = String(body.code || '').trim().toUpperCase();
    if (!code) return err('کد لابی را وارد کنید');
    const lobby = await env.DB.prepare('SELECT * FROM lobbies WHERE code = ? AND closed = 0').bind(code).first<any>();
    if (!lobby) return err('لابی با این کد یافت نشد', 404);
    const isCreator = lobby.creator_id === a.userId;
    const lobbyToken = await signJwt(
      {
        sub: a.userId,
        real_id: a.userId,
        email: a.email,
        phone: a.phone,
        typ: 'lobby',
        lobby_code: code,
        lobby_type: lobby.lobby_type,
        is_creator: isCreator,
        iat: nowSec(),
        exp: nowSec() + 60 * 60 * 12,
      },
      env.JWT_SECRET
    );
    return ok({ code, token: lobbyToken, lobbyType: lobby.lobby_type, maxUsers: 8, expiration: nowSec() + 43200 });
  }

  if (method === 'GET' && path === '/api/v1/lobby/active') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    const rows = await env.DB.prepare(
      `SELECT l.*, u.name as creator_name FROM lobbies l LEFT JOIN users u ON u.id = l.creator_id
       WHERE l.closed = 0 AND l.created_at > ? ORDER BY l.created_at DESC LIMIT 50`
    )
      .bind(nowSec() - 43200)
      .all<any>();
    const lobbies = [];
    for (const l of rows.results) {
      const id = env.LOBBY.idFromName('lb2:' + l.code);
      const stub = env.LOBBY.get(id);
      let users: Array<{ user_id: string; username: string; icon?: string }> = [];
      let alive = false;
      try {
        const info = await stub.fetch(new Request('https://do/info'));
        const j: any = await info.json();
        if (!j.closed && (j.userList || []).length > 0) {
          alive = true;
          users = (j.userList || []).map((x: any) => ({
            user_id: x.user_id,
            username: x.alias || x.username || 'کاربر',
            icon: x.icon || '',
          }));
        } else if (j.closed) {
          await env.DB.prepare('UPDATE lobbies SET closed = 1 WHERE code = ?').bind(l.code).run();
        }
      } catch {
        /* ignore */
      }
      if (!alive) continue;
      lobbies.push({
        code: l.code,
        creater: l.creator_name || l.creator_id,
        is_owner: l.creator_id === a.userId,
        lobbyType: l.lobby_type,
        userplan: 'gold',
        users,
      });
    }
    return ok({ lobbies });
  }

  // ================= RANKING =================
  if (method === 'GET' && path === '/api/v1/ranking') {
    const tiers = await env.DB.prepare('SELECT * FROM rank_tiers ORDER BY level ASC').all<any>();
    const rows = await env.DB.prepare(
      `SELECT s.user_id, u.name, u.username, s.total_minutes FROM user_stats s
       LEFT JOIN users u ON u.id = s.user_id ORDER BY s.total_minutes DESC LIMIT 100`
    ).all<any>();
    const leaderboard = rows.results.map((r, i) => {
      const hours = Math.floor((r.total_minutes || 0) / 60);
      const tier = tierFor(tiers.results, hours);
      return {
        userId: r.user_id,
        displayName: r.name || r.username || 'کاربر',
        position: i + 1,
        totalHours: hours,
        totalMinutes: r.total_minutes || 0,
        rankLevel: tier?.level ?? 1,
        rankName: tier?.name ?? 'تازه‌کار',
        rankColor: tier?.color ?? '#8D99AE',
        rankIcon: tier?.icon ?? '',
        rankImg: tier?.img ?? '',
      };
    });
    return ok({
      leaderboard,
      allRanks: tiers.results.map((t) => ({
        level: t.level,
        name: t.name,
        color: t.color,
        icon: t.icon || '',
        img: t.img || '',
        minHours: t.min_hours,
        maxHours: t.max_hours ?? null,
      })),
    });
  }

  if (method === 'GET' && path === '/api/v1/ranking/me') {
    const a = await auth(request, env);
    if (!a) return err('unauthorized', 401);
    return ok(await rankInfoFor(env, a.userId));
  }

  const rankUserMatch = path.match(/^\/api\/v1\/ranking\/user\/([^/]+)$/);
  if (method === 'GET' && rankUserMatch) {
    const info = await rankInfoFor(env, rankUserMatch[1]);
    return ok({
      userId: info.userId,
      displayName: info.displayName,
      rank: info.rank,
      achievements: [],
    });
  }

  // ================= MUSIC =================
  const musicRoutes: Array<[RegExp, (m: RegExpMatchArray, u: URL, r: Request) => Promise<Response>]> = [
    [/^\/api\/v1\/lobby\/music\/all$/, async (_m, u, r) => musicList(env, u, r, 'all')],
    [/^\/api\/v1\/lobby\/music\/category\/([^/]+)$/, async (m, u, r) => musicList(env, u, r, 'category', m[1])],
    [/^\/api\/v1\/lobby\/music\/new-releases$/, async (_m, u, r) => musicList(env, u, r, 'new')],
    [/^\/api\/v1\/lobby\/music\/trending$/, async (_m, u, r) => musicList(env, u, r, 'trending')],
    [/^\/api\/v1\/lobby\/music\/random$/, async (_m, u, r) => musicList(env, u, r, 'random')],
    [/^\/api\/v1\/lobby\/music\/recently-played$/, async (_m, u, r) => musicList(env, u, r, 'recent')],
    [/^\/api\/v1\/lobby\/music\/recommended$/, async (_m, u, r) => musicList(env, u, r, 'recommended')],
  ];
  for (const [re, handler] of musicRoutes) {
    const m = path.match(re);
    if (m && method === 'GET') return await handler(m, url, request);
  }

  if (method === 'POST' && /^\/api\/v1\/lobby\/music\/([^/]+)\/play$/.test(path)) {
    const musicId = path.split('/')[5];
    await env.DB.prepare('UPDATE musics SET play_count = play_count + 1 WHERE id = ?').bind(musicId).run();
    const devId = request.headers.get('X-Device-Id') || request.headers.get('X-Device-ID') || '';
    if (devId) {
      await env.DB.prepare(
        `INSERT INTO play_history (device_id, music_id, played_at) VALUES (?,?,?)
         ON CONFLICT(device_id, music_id) DO UPDATE SET played_at=excluded.played_at`
      )
        .bind(devId, musicId, nowSec())
        .run();
    }
    return ok({ played: true });
  }

  if (method === 'POST' && path === '/api/v1/lobby/music/history') {
    return ok({ saved: true });
  }

  if (method === 'GET' && path === '/api/v1/lobby/music-categories') {
    const rows = await env.DB.prepare('SELECT * FROM music_categories').all<any>();
    return ok({
      categories: rows.results.map((c) => ({ id: c.id, name: c.name, slug: c.slug, color: c.color, image: c.image })),
      success: true,
    });
  }

  if (method === 'GET' && path === '/api/v1/lobby/artists') {
    const limit = parseInt(url.searchParams.get('limit') || '20', 10);
    const skip = parseInt(url.searchParams.get('skip') || '0', 10);
    const search = (url.searchParams.get('search') || '').toLowerCase();
    const rows = await env.DB.prepare('SELECT * FROM artists ORDER BY name LIMIT ? OFFSET ?').bind(limit, skip).all<any>();
    const artists = rows.results.filter((a) => !search || (a.name + (a.english_name || '')).toLowerCase().includes(search));
    return ok({ artists: artists.map(artistJson), success: true, total: artists.length });
  }

  if (method === 'GET' && path === '/api/v1/lobby/artists/popular') {
    const limit = parseInt(url.searchParams.get('limit') || '10', 10);
    const rows = await env.DB.prepare(
      `SELECT a.*, COUNT(m.id) as track_count FROM artists a LEFT JOIN musics m ON m.artist_id = a.id
       GROUP BY a.id ORDER BY track_count DESC LIMIT ?`
    )
      .bind(limit)
      .all<any>();
    return ok({ artists: rows.results.map(artistJson), success: true, total: rows.results.length });
  }

  if (method === 'GET' && path === '/api/v1/lobby/artists/followed') {
    const devId = request.headers.get('X-Device-Id') || request.headers.get('X-Device-ID') || '';
    const rows = await env.DB.prepare(
      `SELECT a.* FROM artist_follows f JOIN artists a ON a.id = f.artist_id WHERE f.device_id = ?`
    )
      .bind(devId)
      .all<any>();
    return ok({ artists: rows.results.map(artistJson), success: true, total: rows.results.length });
  }

  const artistMatch = path.match(/^\/api\/v1\/lobby\/artist\/([^/]+)$/);
  if (method === 'GET' && artistMatch) {
    const artist = await env.DB.prepare('SELECT * FROM artists WHERE id = ?').bind(artistMatch[1]).first<any>();
    if (!artist) return err('artist not found', 404);
    const tracks = await env.DB.prepare('SELECT * FROM musics WHERE artist_id = ?').bind(artistMatch[1]).all<any>();
    return ok({
      artist: artistJson(artist),
      tracks: tracks.results.map(musicJson),
      success: true,
    });
  }

  const followMatch = path.match(/^\/api\/v1\/lobby\/artist\/([^/]+)\/(follow|unfollow|follow-status)$/);
  if (followMatch) {
    const [, artistId, action] = followMatch;
    const devId = request.headers.get('X-Device-Id') || request.headers.get('X-Device-ID') || '';
    if (method === 'GET' && action === 'follow-status') {
      const f = await env.DB.prepare('SELECT 1 as x FROM artist_follows WHERE device_id = ? AND artist_id = ?')
        .bind(devId, artistId)
        .first();
      return json({ success: true, isFollowing: !!f });
    }
    if (method === 'POST' && action === 'follow') {
      await env.DB.prepare('INSERT OR IGNORE INTO artist_follows (device_id, artist_id, created_at) VALUES (?,?,?)')
        .bind(devId, artistId, nowSec())
        .run();
      return json({ success: true, isFollowing: true });
    }
    if (method === 'POST' && action === 'unfollow') {
      await env.DB.prepare('DELETE FROM artist_follows WHERE device_id = ? AND artist_id = ?')
        .bind(devId, artistId)
        .run();
      return json({ success: true, isFollowing: false });
    }
  }

  if (path === '/' || path === '/health') {
    return json({ status: 'ok', app: env.APP_NAME || 'hamfilm', time: new Date().toISOString() });
  }

  return err('not found: ' + method + ' ' + path, 404);
}

// ---------- domain helpers ----------
function planJson(p: any) {
  let features: string[] = [];
  try { features = JSON.parse(p.features); } catch { /* noop */ }
  return {
    id: p.id,
    name: p.name,
    description: p.description || '',
    price: p.price,
    priceFormatted: p.price_formatted,
    duration: p.duration_days,
    durationDays: p.duration_days,
    features,
    type: p.type,
    users: p.users,
  };
}

function tierFor(tiers: any[], hours: number): any | null {
  let best: any = null;
  for (const t of tiers) {
    if (hours >= t.min_hours && (t.max_hours == null || hours < t.max_hours)) return t;
    if (hours >= t.min_hours) best = t;
  }
  return best ?? tiers[0];
}

async function rankInfoFor(env: Env, userId: string) {
  const tiers = await env.DB.prepare('SELECT * FROM rank_tiers ORDER BY level ASC').all<any>();
  const s = await env.DB.prepare('SELECT total_minutes FROM user_stats WHERE user_id = ?').bind(userId).first<any>();
  const totalMinutes = s?.total_minutes ?? 0;
  const hours = Math.floor(totalMinutes / 60);
  const tier = tierFor(tiers.results, hours);
  const next = tiers.results.find((t) => t.level === (tier?.level ?? 1) + 1);
  const isMax = !next;
  const progress = isMax
    ? 100
    : Math.min(
        100,
        Math.round(((hours - (tier?.min_hours ?? 0)) / Math.max(1, (next?.min_hours ?? 1) - (tier?.min_hours ?? 0))) * 100)
      );
  const posRow = await env.DB.prepare('SELECT COUNT(*) + 1 as pos FROM user_stats WHERE total_minutes > ?')
    .bind(totalMinutes)
    .first<any>();
  const user = await env.DB.prepare('SELECT name, username FROM users WHERE id = ?').bind(userId).first<any>();
  return {
    userId,
    displayName: user?.name || user?.username || 'کاربر',
    position: posRow?.pos ?? 1,
    rank: {
      name: tier?.name ?? 'تازه‌کار',
      level: tier?.level ?? 1,
      totalHours: hours,
      totalMinutes,
      progress,
      hoursToNext: isMax ? 0 : Math.max(0, (next?.min_hours ?? 0) - hours),
      isMaxRank: isMax,
      nextRank: next?.name ?? '',
      color: tier?.color ?? '#8D99AE',
      icon: tier?.icon ?? '',
      img: tier?.img ?? '',
    },
  };
}

function musicJson(m: any) {
  return {
    id: m.id,
    name: m.name,
    artist: m.artist_name || '',
    artistId: m.artist_id,
    artistName: m.artist_name || '',
    artistInfo: null,
    audioUrl: m.audio_url,
    coverImage: m.cover_image || '',
    duration: m.duration ?? 0,
    playCount: m.play_count ?? 0,
    categoryId: m.category_id || '',
    categoryName: '',
    categoryColor: '',
  };
}

function artistJson(a: any) {
  return {
    id: a.id,
    name: a.name,
    englishName: a.english_name || '',
    bio: a.bio || '',
    image: a.image || '',
    coverImage: a.cover_image || '',
    followers: 0,
    monthlyListeners: 0,
    trackCount: a.track_count ?? 0,
    verified: !!a.verified,
    genres: (() => {
      try { return JSON.parse(a.genres || '[]'); } catch { return []; }
    })(),
    socialLinks: { spotify: '', instagram: '', telegram: '', twitter: '', soundcloud: '' },
  };
}

async function musicList(
  env: Env,
  url: URL,
  request: Request,
  kind: string,
  categoryId?: string
): Promise<Response> {
  const limit = Math.min(100, parseInt(url.searchParams.get('limit') || '30', 10));
  const skip = parseInt(url.searchParams.get('skip') || '0', 10);
  const search = (url.searchParams.get('search') || '').toLowerCase();
  const devId = request.headers.get('X-Device-Id') || request.headers.get('X-Device-ID') || '';

  let rows;
  if (kind === 'recent' && devId) {
    rows = await env.DB.prepare(
      `SELECT m.* FROM play_history h JOIN musics m ON m.id = h.music_id
       WHERE h.device_id = ? ORDER BY h.played_at DESC LIMIT ? OFFSET ?`
    )
      .bind(devId, limit, skip)
      .all<any>();
    if (rows.results.length === 0) {
      rows = await env.DB.prepare('SELECT * FROM musics ORDER BY play_count DESC LIMIT ? OFFSET ?')
        .bind(limit, skip)
        .all<any>();
    }
  } else if (kind === 'category') {
    rows = await env.DB.prepare('SELECT * FROM musics WHERE category_id = ? ORDER BY play_count DESC LIMIT ? OFFSET ?')
      .bind(categoryId!, limit, skip)
      .all<any>();
  } else if (kind === 'new') {
    rows = await env.DB.prepare('SELECT * FROM musics ORDER BY rowid DESC LIMIT ? OFFSET ?').bind(limit, skip).all<any>();
  } else if (kind === 'trending' || kind === 'recommended' || kind === 'recent') {
    rows = await env.DB.prepare('SELECT * FROM musics ORDER BY play_count DESC LIMIT ? OFFSET ?').bind(limit, skip).all<any>();
  } else if (kind === 'random') {
    rows = await env.DB.prepare('SELECT * FROM musics ORDER BY RANDOM() LIMIT ?').bind(limit).all<any>();
  } else {
    rows = await env.DB.prepare('SELECT * FROM musics ORDER BY name LIMIT ? OFFSET ?').bind(limit, skip).all<any>();
  }

  let musics = rows.results.map(musicJson);
  if (search) musics = musics.filter((m) => (m.name + m.artistName).toLowerCase().includes(search));
  return ok({ musics, success: true, total: musics.length });
}

function preParseJwt(token: string): Record<string, unknown> | null {
  try {
    const mid = token.split('.')[1];
    if (!mid) return null;
    const jsonStr = atob(mid.replace(/-/g, '+').replace(/_/g, '/'));
    return JSON.parse(jsonStr);
  } catch {
    return null;
  }
}
