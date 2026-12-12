const API_BASE = 'https://hamfilm-backend.amirnikione.workers.dev';
const WS_BASE = 'wss://hamfilm-backend.amirnikione.workers.dev/ws';

const AVATARS = [
  '/assets/avatars/avatar_foxy.png',
  '/assets/avatars/avatar_gorbeh.png',
  '/assets/avatars/avatar_jojeh.png',
  '/assets/avatars/avatar_khargoosh.png',
  '/assets/avatars/avatar_meymo.png',
  '/assets/avatars/avatar_panda.png',
  '/assets/avatars/avatar_shipy.png',
  '/assets/avatars/avatar_tems.png',
];

const STICKERS = [
  '/assets/stickers/sticker_meme_popcorn.png',
  '/assets/stickers/sticker_meme_laugh.png',
  '/assets/stickers/sticker_meme_cool.png',
  '/assets/stickers/sticker_meme_cry.png',
  '/assets/stickers/sticker_meme_panic.png',
  '/assets/stickers/sticker_meme_angry.png',
  '/assets/stickers/sticker_pishi_cat_happy.png',
  '/assets/stickers/sticker_pishi_love4you.png',
  '/assets/stickers/sticker_pishi_peace.png',
  '/assets/stickers/sticker_anim_catgirl_cozy.png',
  '/assets/stickers/sticker_love_hug.gif',
  '/assets/stickers/sticker_love_kiss.gif',
];

const state = {
  token: localStorage.getItem('hf_token') || '',
  deviceId: localStorage.getItem('hf_dev') || ('web_' + Math.random().toString(36).slice(2, 10)),
  avatar: localStorage.getItem('hf_avatar') || AVATARS[0],
  user: null,
  plan: null,
  rank: null,
  tab: 'home', // home | music | ranking | plans | profile
  authTab: 'login',
  useOtp: false,
  otpSent: false,
  devOtp: '',
  activeLobbies: [],
  lobby: null, // { code, token, type, ws, members, messages, mode, url, playing, time, mySocketId, isCreator, micEnabled, voiceKey, session, seq, showStickers }
};
localStorage.setItem('hf_dev', state.deviceId);

function toast(msg) {
  const el = document.getElementById('toast');
  el.textContent = msg;
  el.classList.remove('hidden');
  setTimeout(() => el.classList.add('hidden'), 3000);
}

async function api(method, path, body) {
  const headers = { 'Content-Type': 'application/json', 'X-Device-ID': state.deviceId };
  if (state.token) headers['Authorization'] = 'Bearer ' + state.token;
  const res = await fetch(API_BASE + path, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  return res.json();
}

async function init() {
  if (state.token) {
    const u = await api('GET', '/api/v1/user');
    if (u.status === 'success') {
      state.user = u.data;
      await refreshMeta();
    } else {
      state.token = '';
      localStorage.removeItem('hf_token');
    }
  }
  render();
}

async function refreshMeta() {
  const [p, r, l] = await Promise.all([
    api('GET', '/api/v1/user/plan'),
    api('GET', '/api/v1/ranking/me'),
    api('GET', '/api/v1/lobby/active'),
  ]);
  state.plan = p.status === 'success' ? p.data : null;
  state.rank = r.status === 'success' ? r.data : null;
  state.activeLobbies = l.status === 'success' && l.data?.lobbies ? l.data.lobbies : [];
}

function render() {
  const root = document.getElementById('app');
  if (!state.user) {
    root.innerHTML = renderAuth();
    bindAuth();
    return;
  }
  if (state.lobby) {
    root.innerHTML = renderLobby();
    bindLobby();
    return;
  }
  root.innerHTML = `
    <header class="topbar">
      <div class="brand">
        <img src="/assets/images/logo.png" alt="HamFilm" />
        <span>هم‌فیلم</span>
      </div>
      <nav class="nav">
        <button class="nav-btn ${state.tab === 'home' ? 'active' : ''}" data-tab="home">خانه</button>
        <button class="nav-btn ${state.tab === 'music' ? 'active' : ''}" data-tab="music">موزیک</button>
        <button class="nav-btn ${state.tab === 'ranking' ? 'active' : ''}" data-tab="ranking">رتبه‌بندی</button>
        <button class="nav-btn ${state.tab === 'plans' ? 'active' : ''}" data-tab="plans">اشتراک</button>
        <button class="nav-btn ${state.tab === 'profile' ? 'active' : ''}" data-tab="profile">پروفایل</button>
      </nav>
    </header>
    <main class="container" id="main-view"></main>
  `;
  document.querySelectorAll('[data-tab]').forEach((b) => {
    b.onclick = () => {
      state.tab = b.dataset.tab;
      render();
    };
  });
  const main = document.getElementById('main-view');
  if (state.tab === 'home') renderHome(main);
  else if (state.tab === 'music') renderMusicExplore(main);
  else if (state.tab === 'ranking') renderRanking(main);
  else if (state.tab === 'plans') renderPlans(main);
  else if (state.tab === 'profile') renderProfile(main);
}

// ---------- AUTH ----------
function renderAuth() {
  return `
    <div class="auth-wrap">
      <div class="auth-box">
        <div style="text-align:center;margin-bottom:20px;">
          <img src="/assets/images/logo.png" style="width:72px;height:72px;border-radius:18px;margin-bottom:10px;" />
          <h1 style="font-size:26px;font-weight:900;">هم‌فیلم</h1>
          <p style="color:var(--text-sec);font-size:13px;">تماشای گروهی فیلم و گوش دادن همزمان به موزیک</p>
        </div>
        <div class="card">
          <div class="tabs">
            <button class="tab ${state.authTab === 'login' ? 'active' : ''}" id="tab-login">ورود</button>
            <button class="tab ${state.authTab === 'register' ? 'active' : ''}" id="tab-reg">ثبت‌نام</button>
          </div>
          <div style="display:flex;flex-direction:column;gap:12px;">
            <input class="input" id="auth-phone" placeholder="شماره موبایل (مثال: 09123456789)" />
            ${state.authTab === 'register' ? `<input class="input" id="auth-name" placeholder="نام نمایشی (اختیاری)" />` : ''}
            ${
              state.authTab === 'login' && state.useOtp
                ? (state.otpSent
                    ? `${state.devOtp ? `<div style="background:var(--indigo-soft);padding:8px;border-radius:10px;text-align:center;font-weight:700;">کد تایید آزمایشی: ${state.devOtp}</div>` : ''}
                       <input class="input" id="auth-otp" placeholder="کد تایید ۶ رقمی" />`
                    : '')
                : `<input class="input" id="auth-pass" type="password" placeholder="رمز عبور" />`
            }
            <button class="btn btn-gold" id="auth-submit">
              ${state.authTab === 'register' ? 'ساخت حساب کاربری' : state.useOtp ? (state.otpSent ? 'تایید و ورود' : 'ارسال کد تایید') : 'ورود به هم‌فیلم'}
            </button>
            ${
              state.authTab === 'login'
                ? `<button class="btn btn-surface" id="toggle-otp">${state.useOtp ? 'ورود با رمز عبور' : 'ورود سریع با کد یکبار مصرف (OTP)'}</button>`
                : ''
            }
          </div>
        </div>
      </div>
    </div>
  `;
}

function bindAuth() {
  document.getElementById('tab-login').onclick = () => { state.authTab = 'login'; render(); };
  document.getElementById('tab-reg').onclick = () => { state.authTab = 'register'; state.useOtp = false; render(); };
  const toggle = document.getElementById('toggle-otp');
  if (toggle) toggle.onclick = () => { state.useOtp = !state.useOtp; state.otpSent = false; render(); };

  document.getElementById('auth-submit').onclick = async () => {
    const phone = document.getElementById('auth-phone').value.trim();
    if (state.authTab === 'register') {
      const pass = document.getElementById('auth-pass').value;
      const name = document.getElementById('auth-name').value.trim();
      const res = await api('POST', '/api/v1/register', { phone_number: phone, password: pass, name });
      if (res.status === 'success') {
        state.token = res.data.token;
        localStorage.setItem('hf_token', state.token);
        await init();
      } else toast(res.message);
      return;
    }
    if (state.useOtp) {
      if (!state.otpSent) {
        const res = await api('POST', '/api/v1/login/send-otp', { identity: phone });
        if (res.status === 'success') {
          state.otpSent = true;
          state.devOtp = res.data?.dev_code || '';
          render();
        } else toast(res.message);
      } else {
        const otp = document.getElementById('auth-otp').value.trim();
        const res = await api('POST', '/api/v1/login/verify-otp', { identity: phone, otp_code: otp });
        if (res.status === 'success') {
          state.token = res.data;
          localStorage.setItem('hf_token', state.token);
          await init();
        } else toast(res.message);
      }
      return;
    }
    const pass = document.getElementById('auth-pass').value;
    const res = await api('POST', '/api/v1/login', { email: phone, password: pass });
    if (res.status === 'success') {
      state.token = res.data;
      localStorage.setItem('hf_token', state.token);
      await init();
    } else toast(res.message);
  };
}

// ---------- HOME ----------
function renderHome(main) {
  const rank = state.rank?.rank;
  main.innerHTML = `
    <div class="hero">
      <span class="badge">سینمای آنلاین هم‌فیلم</span>
      <h2 style="font-size:24px;font-weight:900;margin-bottom:8px;">سلام ${state.user.name || 'کاربر'} 👋</h2>
      <p style="color:var(--text-sec);margin-bottom:18px;">
        ${rank ? `${rank.icon || '🏆'} رتبه: ${rank.name} (${rank.totalHours} ساعت تماشا) — ` : ''}
        لابی بساز و فیلم یا موزیک رو همزمان با دوستانت تجربه کن!
      </p>
      <div style="display:flex;gap:10px;flex-wrap:wrap;">
        <button class="btn btn-gold" id="btn-new-movie">🎬 ساخت لابی فیلم</button>
        <button class="btn btn-indigo" id="btn-new-music">🎵 ساخت لابی موزیک</button>
      </div>
    </div>

    <div class="grid-2" style="margin-bottom:20px;">
      <div class="card">
        <h3 style="margin-bottom:10px;">ورود با کد لابی</h3>
        <div style="display:flex;gap:8px;">
          <input class="input" id="join-code-input" placeholder="کد ۸ کاراکتری..." style="text-transform:uppercase;" />
          <button class="btn btn-gold" id="btn-join-code">ورود</button>
        </div>
      </div>
      <div class="card">
        <h3 style="margin-bottom:6px;">وضعیت اشتراک</h3>
        <p style="color:var(--text-sec);font-size:13px;">
          ${state.plan ? `اشتراک فعال: ${state.plan.name} (${state.plan.durationDays} روز باقی‌مانده)` : 'اشتراک فعالی ندارید — برای امکانات بیشتر به بخش اشتراک بروید.'}
        </p>
      </div>
    </div>

    <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:10px;">
      <h3>لابی‌های فعال</h3>
      <button class="btn btn-surface" id="btn-refresh-lobbies">بروزرسانی</button>
    </div>
    <div class="grid-3">
      ${
        state.activeLobbies.length === 0
          ? `<div class="card" style="color:var(--text-sec);text-align:center;">در حال حاضر لابی فعالی نیست</div>`
          : state.activeLobbies
              .map(
                (l) => `
          <div class="card" style="display:flex;justify-content:space-between;align-items:center;">
            <div>
              <div style="font-weight:800;">${l.lobbyType === 'music' ? '🎵' : '🎬'} لابی ${l.code}</div>
              <div style="font-size:12px;color:var(--text-sec);">میزبان: ${l.creater} • ${(l.users || []).length} نفر</div>
            </div>
            <button class="btn btn-gold" data-join="${l.code}">پیوستن</button>
          </div>
        `
              )
              .join('')
      }
    </div>
  `;

  document.getElementById('btn-new-movie').onclick = () => createLobby('movie');
  document.getElementById('btn-new-music').onclick = () => createLobby('music');
  document.getElementById('btn-join-code').onclick = () => joinLobby(document.getElementById('join-code-input').value);
  document.getElementById('btn-refresh-lobbies').onclick = async () => {
    await refreshMeta();
    render();
  };
  document.querySelectorAll('[data-join]').forEach((b) => {
    b.onclick = () => joinLobby(b.dataset.join);
  });
}

async function createLobby(type) {
  const res = await api('POST', '/api/v1/lobby/create-token', { lobbyType: type });
  if (res.status === 'success') {
    enterLobby(res.data.code, res.data.token, type);
  } else toast(res.message);
}

async function joinLobby(code) {
  const c = (code || '').trim().toUpperCase();
  if (!c) return toast('کد لابی را وارد کنید');
  const res = await api('POST', '/api/v1/lobby/join-token', { code: c });
  if (res.status === 'success') {
    enterLobby(res.data.code, res.data.token, res.data.lobbyType);
  } else toast(res.message || 'لابی یافت نشد');
}

// ---------- LOBBY (MOVIE & MUSIC) ----------
function enterLobby(code, token, type) {
  const ws = new WebSocket(`${WS_BASE}?token=${encodeURIComponent(token)}`);
  ws.binaryType = 'arraybuffer';

  state.lobby = {
    code,
    token,
    type,
    ws,
    members: [],
    messages: [],
    mode: type === 'music' ? 'music' : 'link',
    url: '',
    playing: false,
    time: 0,
    mySocketId: '',
    isCreator: false,
    micEnabled: false,
    voiceKey: null,
    session: 1,
    seq: 0,
    showStickers: false,
    musicMeta: null,
    musics: [],
    audioCtx: null,
    micStream: null,
  };

  ws.onopen = () => {
    ws.send(JSON.stringify({ type: 'basemsg-join-to-lobby', data: token }));
    ws.send(JSON.stringify({ type: 'basemsg-get-voice-token' }));
    if (type === 'music') {
      api('GET', '/api/v1/lobby/music/trending').then((r) => {
        if (r.status === 'success' && state.lobby) {
          state.lobby.musics = r.data?.musics || [];
          render();
        }
      });
    }
  };

  ws.onmessage = async (ev) => {
    if (ev.data instanceof ArrayBuffer) {
      await handleVoiceBinary(ev.data);
      return;
    }
    let msg;
    try { msg = JSON.parse(ev.data); } catch { return; }
    const lb = state.lobby;
    if (!lb) return;

    if (msg.type === 'basemsg-join-to-lobby' && msg.state === 1) {
      lb.mySocketId = msg.data.unit_socket_id;
      lb.isCreator = !!msg.data.is_creator;
      lb.session = msg.data.session || 1;
      ws.send(JSON.stringify({ type: 'basemsg-alias', data: { name: state.user.name || 'کاربر', icon: state.avatar } }));
      lb.messages.push({ sys: true, text: `به لابی ${code} متصل شدید` });
      render();
    } else if (msg.type === 'basemsg-lobby-users') {
      lb.members = msg.data || [];
      renderLobbySide();
    } else if (msg.type === 'basemsg-playback-sync') {
      lb.url = msg.data.vlink || '';
      lb.mode = msg.data.mode || lb.mode;
      lb.playing = msg.data.playing === 'play';
      lb.time = msg.data.currentTime || 0;
      render();
      syncMediaElement(lb.time, lb.playing);
    } else if (msg.type === 'basemsg-change-vlink') {
      lb.url = msg.data.nlink || msg.data.url || '';
      lb.mode = msg.data.type || 'link';
      lb.playing = false;
      lb.time = 0;
      render();
    } else if (msg.type === 'basemsg-play-pause') {
      const play = msg.data === 'play';
      lb.playing = play;
      lb.time = msg.currentTime ?? lb.time;
      syncMediaElement(lb.time, play);
    } else if (msg.type === 'basemsg-click-bar') {
      lb.time = msg.data.currentTime || 0;
      syncMediaElement(lb.time, null);
    } else if (msg.type === 'basemsg-music-metadata') {
      lb.musicMeta = msg.data;
      lb.url = msg.data.audioUrl || '';
      lb.playing = true;
      render();
      syncMediaElement(0, true);
    } else if (msg.type === 'basemsg-chat') {
      const sender = lb.members.find((m) => m.user_id === msg.user_id);
      lb.messages.push({
        me: msg.user_id === lb.mySocketId,
        sender: sender?.alias || 'کاربر',
        text: msg.data?.text || '',
        sticker: msg.data?.sticker || '',
      });
      if (msg.user_id !== lb.mySocketId) {
        new Audio('/assets/audio/notification_sound.mp3').play().catch(() => {});
      }
      renderLobbyChat();
    } else if (msg.type === 'basemsg-voice-token' && msg.data?.key) {
      const raw = Uint8Array.from(atob(msg.data.key), (c) => c.charCodeAt(0));
      lb.voiceKey = await crypto.subtle.importKey('raw', raw, 'AES-GCM', false, ['encrypt', 'decrypt']);
    } else if (msg.type === 'basemsg-close-lobby') {
      toast('لابی بسته شد');
      leaveLobby();
    }
  };

  state.lobby.pingTimer = setInterval(() => {
    if (ws.readyState === 1) ws.send(JSON.stringify({ type: 'ping' }));
  }, 20000);

  render();
}

function syncMediaElement(time, play) {
  const el = document.getElementById('lobby-media');
  if (!el) return;
  if (Math.abs((el.currentTime || 0) - time) > 1.8) el.currentTime = time;
  if (play === true) el.play().catch(() => {});
  else if (play === false) el.pause();
}

function leaveLobby() {
  const lb = state.lobby;
  if (!lb) return;
  clearInterval(lb.pingTimer);
  if (lb.micStream) lb.micStream.getTracks().forEach((t) => t.stop());
  try { lb.ws.send(JSON.stringify({ type: 'basemsg-exit-lobby' })); lb.ws.close(); } catch {}
  state.lobby = null;
  refreshMeta().then(render);
}

function renderLobby() {
  const lb = state.lobby;
  const isMusic = lb.type === 'music';
  return `
    <header class="topbar">
      <div class="brand">
        <span>${isMusic ? '🎵' : '🎬'} لابی ${lb.code}</span>
        <button class="btn btn-surface" id="copy-code" style="padding:5px 10px;font-size:12px;">کپی کد</button>
      </div>
      <div style="display:flex;gap:8px;">
        <button class="btn ${lb.micEnabled ? 'btn-gold' : 'btn-surface'}" id="toggle-mic">
          ${lb.micEnabled ? '🎙️ میکروفون باز' : '🔇 میکروفون'}
        </button>
        ${lb.isCreator ? `<button class="btn btn-danger" id="close-lobby">بستن لابی</button>` : ''}
        <button class="btn btn-surface" id="exit-lobby">خروج</button>
      </div>
    </header>
    <div class="container">
      <div class="lobby-layout">
        <div>
          <div class="player-box">
            ${
              isMusic
                ? `<div style="text-align:center;padding:24px;width:100%;">
                     <div style="font-size:42px;margin-bottom:8px;">🎧</div>
                     <div style="font-weight:800;font-size:18px;">${lb.musicMeta?.name || 'آهنگی انتخاب نشده'}</div>
                     <div style="color:var(--text-sec);font-size:13px;margin-bottom:14px;">${lb.musicMeta?.artistName || ''}</div>
                     <audio id="lobby-media" controls src="${lb.url}" style="width:90%;"></audio>
                   </div>`
                : lb.mode === 'webview' && lb.url
                ? `<iframe src="${lb.url}" allowfullscreen></iframe>`
                : lb.url
                ? `<video id="lobby-media" controls src="${lb.url}"></video>`
                : `<div style="color:var(--text-sec);text-align:center;">هنوز ویدیویی تنظیم نشده است</div>`
            }
          </div>
          ${
            !isMusic
              ? `<div class="card" style="margin-top:12px;display:flex;gap:8px;flex-wrap:wrap;">
                   <select class="input" id="mode-select" style="width:160px;">
                     <option value="link" ${lb.mode === 'link' ? 'selected' : ''}>لینک مستقیم</option>
                     <option value="webview" ${lb.mode === 'webview' ? 'selected' : ''}>صفحه وب / آپارات</option>
                     <option value="radio" ${lb.mode === 'radio' ? 'selected' : ''}>رادیو</option>
                   </select>
                   <input class="input" id="vlink-input" placeholder="لینک ویدیو یا صفحه وب..." value="${lb.url}" style="flex:1;" />
                   <button class="btn btn-gold" id="set-vlink">پخش برای همه</button>
                   <label class="btn btn-indigo" style="cursor:pointer;">
                     فایل سیستم <input type="file" id="local-file" accept="video/*" class="hidden" />
                   </label>
                 </div>`
              : `<div class="card" style="margin-top:12px;max-height:240px;overflow-y:auto;">
                   <h4 style="margin-bottom:10px;">انتخاب آهنگ</h4>
                   ${(lb.musics || [])
                     .map(
                       (m) => `
                     <div style="display:flex;justify-content:space-between;align-items:center;padding:6px 0;border-bottom:1px solid var(--border);">
                       <div><b>${m.name}</b> <span style="color:var(--text-sec);font-size:12px;">— ${m.artistName}</span></div>
                       <button class="btn btn-gold" data-play-music='${JSON.stringify(m).replace(/'/g, '&apos;')}' style="padding:5px 12px;">پخش</button>
                     </div>`
                     )
                     .join('')}
                 </div>`
          }
          <div class="card" style="margin-top:12px;" id="lobby-members"></div>
        </div>
        <div class="chat-box">
          <div class="chat-messages" id="chat-messages"></div>
          <div class="stickers-grid ${lb.showStickers ? '' : 'hidden'}" id="stickers-grid">
            ${STICKERS.map((s) => `<img src="${s}" data-sticker="${s}" />`).join('')}
          </div>
          <div class="chat-input-row">
            <button class="btn btn-surface" id="toggle-stickers">😊</button>
            <input class="input" id="chat-input" placeholder="پیام بنویسید..." />
            <button class="btn btn-gold" id="send-chat">ارسال</button>
          </div>
        </div>
      </div>
    </div>
  `;
}

function renderLobbySide() {
  const el = document.getElementById('lobby-members');
  if (!el || !state.lobby) return;
  el.innerHTML = `<h4 style="margin-bottom:8px;">اعضای آنلاین (${state.lobby.members.length})</h4>` +
    state.lobby.members.map((m) => `
      <span style="display:inline-flex;align-items:center;gap:6px;background:var(--surface);padding:6px 10px;border-radius:99px;margin:4px;font-size:13px;">
        <img src="${m.icon && m.icon.startsWith('/') ? m.icon : AVATARS[0]}" style="width:22px;height:22px;border-radius:50%;" />
        ${m.alias} ${m.is_creator ? '👑' : ''} ${m.mic_enabled ? '🎙️' : ''}
      </span>
    `).join('');
}

function renderLobbyChat() {
  const el = document.getElementById('chat-messages');
  if (!el || !state.lobby) return;
  el.innerHTML = state.lobby.messages.map((m) =>
    m.sys
      ? `<div class="msg sys">${m.text}</div>`
      : `<div class="msg ${m.me ? 'me' : ''}">
           <div class="msg-sender">${m.sender}</div>
           ${m.sticker ? `<img src="${m.sticker}" style="width:84px;height:84px;object-fit:contain;" />` : ''}
           ${m.text ? `<div>${m.text}</div>` : ''}
         </div>`
  ).join('');
  el.scrollTop = el.scrollHeight;
}

function bindLobby() {
  const lb = state.lobby;
  renderLobbySide();
  renderLobbyChat();

  document.getElementById('copy-code').onclick = () => {
    navigator.clipboard.writeText(lb.code);
    toast('کد لابی کپی شد');
  };
  document.getElementById('exit-lobby').onclick = leaveLobby;
  const closeBtn = document.getElementById('close-lobby');
  if (closeBtn) closeBtn.onclick = () => {
    lb.ws.send(JSON.stringify({ type: 'basemsg-close-lobby' }));
    leaveLobby();
  };

  document.getElementById('toggle-mic').onclick = toggleWebMic;
  document.getElementById('toggle-stickers').onclick = () => {
    lb.showStickers = !lb.showStickers;
    document.getElementById('stickers-grid').classList.toggle('hidden', !lb.showStickers);
  };
  document.querySelectorAll('[data-sticker]').forEach((img) => {
    img.onclick = () => {
      lb.ws.send(JSON.stringify({ type: 'basemsg-chat', data: { text: '', sticker: img.dataset.sticker } }));
      lb.showStickers = false;
      document.getElementById('stickers-grid').classList.add('hidden');
    };
  });

  const sendChat = () => {
    const inp = document.getElementById('chat-input');
    const t = inp.value.trim();
    if (!t) return;
    lb.ws.send(JSON.stringify({ type: 'basemsg-chat', data: { text: t } }));
    inp.value = '';
  };
  document.getElementById('send-chat').onclick = sendChat;
  document.getElementById('chat-input').onkeydown = (e) => { if (e.key === 'Enter') sendChat(); };

  const setVlink = document.getElementById('set-vlink');
  if (setVlink) {
    setVlink.onclick = () => {
      const url = document.getElementById('vlink-input').value.trim();
      const type = document.getElementById('mode-select').value;
      if (url) lb.ws.send(JSON.stringify({ type: 'basemsg-change-vlink', data: { nlink: url, type, vcurrenttime: 0 } }));
    };
  }
  const localFile = document.getElementById('local-file');
  if (localFile) {
    localFile.onchange = (e) => {
      const f = e.target.files[0];
      if (!f) return;
      lb.url = URL.createObjectURL(f);
      lb.mode = 'shared';
      lb.ws.send(JSON.stringify({ type: 'basemsg-change-mode', data: { mode: 'shared', fileName: f.name } }));
      render();
    };
  }

  document.querySelectorAll('[data-play-music]').forEach((b) => {
    b.onclick = () => {
      const m = JSON.parse(b.dataset.playMusic);
      lb.ws.send(JSON.stringify({ type: 'basemsg-music-metadata', data: m }));
    };
  });

  const media = document.getElementById('lobby-media');
  if (media) {
    media.onplay = () => lb.ws.send(JSON.stringify({ type: 'basemsg-play-pause', data: 'play', currentTime: media.currentTime }));
    media.onpause = () => lb.ws.send(JSON.stringify({ type: 'basemsg-play-pause', data: 'pause', currentTime: media.currentTime }));
    media.onseeked = () => lb.ws.send(JSON.stringify({ type: 'basemsg-click-bar', data: { currentTime: media.currentTime } }));
  }
}

async function toggleWebMic() {
  const lb = state.lobby;
  if (!lb) return;
  if (!lb.micEnabled) {
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      const ctx = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: 16000 });
      const src = ctx.createMediaStreamSource(stream);
      const proc = ctx.createScriptProcessor(1024, 1, 1);
      proc.onaudioprocess = async (e) => {
        if (!lb.micEnabled || !lb.voiceKey || lb.ws.readyState !== 1) return;
        const f32 = e.inputBuffer.getChannelData(0);
        const pcm = new Int16Array(f32.length);
        for (let i = 0; i < f32.length; i++) pcm[i] = Math.max(-32768, Math.min(32767, f32[i] * 32767));
        const nonce = crypto.getRandomValues(new Uint8Array(12));
        const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, lb.voiceKey, pcm.buffer);
        const out = new Uint8Array(7 + 12 + ct.byteLength);
        const dv = new DataView(out.buffer);
        out[0] = 0x10;
        dv.setUint32(1, lb.session, false);
        dv.setUint16(5, (lb.seq++) & 0xffff, false);
        out.set(nonce, 7);
        out.set(new Uint8Array(ct), 19);
        lb.ws.send(out.buffer);
      };
      src.connect(proc);
      proc.connect(ctx.destination);
      lb.audioCtx = ctx;
      lb.micStream = stream;
      lb.micEnabled = true;
      lb.ws.send(JSON.stringify({ type: 'basemsg-mic-status', data: { enabled: true } }));
      render();
    } catch {
      toast('دسترسی میکروفون داده نشد');
    }
  } else {
    lb.micEnabled = false;
    if (lb.micStream) lb.micStream.getTracks().forEach((t) => t.stop());
    if (lb.audioCtx) lb.audioCtx.close();
    lb.ws.send(JSON.stringify({ type: 'basemsg-mic-status', data: { enabled: false } }));
    render();
  }
}

async function handleVoiceBinary(buf) {
  const lb = state.lobby;
  if (!lb || !lb.voiceKey || buf.byteLength < 7 + 12 + 16) return;
  const bytes = new Uint8Array(buf);
  if (bytes[0] !== 0x10) return;
  try {
    const nonce = bytes.slice(7, 19);
    const ct = bytes.slice(19);
    const plain = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: nonce }, lb.voiceKey, ct);
    const pcm = new Int16Array(plain);
    lb.playCtx = lb.playCtx || new (window.AudioContext || window.webkitAudioContext)({ sampleRate: 16000 });
    const ab = lb.playCtx.createBuffer(1, pcm.length, 16000);
    const ch = ab.getChannelData(0);
    for (let i = 0; i < pcm.length; i++) ch[i] = pcm[i] / 32768;
    const s = lb.playCtx.createBufferSource();
    s.buffer = ab;
    s.connect(lb.playCtx.destination);
    s.start();
  } catch {}
}

// ---------- EXPLORE / RANKING / PLANS / PROFILE ----------
async function renderMusicExplore(main) {
  main.innerHTML = `<div class="card">در حال بارگذاری موزیک‌ها...</div>`;
  const [mRes, aRes] = await Promise.all([api('GET', '/api/v1/lobby/music/all'), api('GET', '/api/v1/lobby/artists/popular')]);
  const musics = mRes.data?.musics || [];
  const artists = aRes.data?.artists || [];
  main.innerHTML = `
    <h3 style="margin-bottom:10px;">هنرمندان محبوب</h3>
    <div style="display:flex;gap:10px;overflow-x:auto;margin-bottom:18px;">
      ${artists.map((a) => `<div class="card" style="min-width:140px;text-align:center;"><b>${a.name}</b><div style="font-size:12px;color:var(--text-sec);">${a.englishName}</div></div>`).join('')}
    </div>
    <h3 style="margin-bottom:10px;">کاتالوگ موزیک</h3>
    <div class="grid-2">
      ${musics.map((m) => `
        <div class="card">
          <div style="font-weight:800;">${m.name}</div>
          <div style="color:var(--text-sec);font-size:12px;margin-bottom:8px;">${m.artistName} • ${m.playCount} پخش</div>
          <audio controls src="${m.audioUrl}" style="width:100%;"></audio>
        </div>
      `).join('')}
    </div>
  `;
}

async function renderRanking(main) {
  main.innerHTML = `<div class="card">در حال بارگذاری...</div>`;
  const res = await api('GET', '/api/v1/ranking');
  const lb = res.data?.leaderboard || [];
  const tiers = res.data?.allRanks || [];
  main.innerHTML = `
    <h3 style="margin-bottom:10px;">سطوح رتبه‌بندی</h3>
    <div style="display:flex;gap:10px;overflow-x:auto;margin-bottom:18px;">
      ${tiers.map((t) => `<div class="card" style="min-width:110px;text-align:center;"><div style="font-size:24px;">${t.icon}</div><b>${t.name}</b><div style="font-size:11px;color:var(--text-sec);">${t.minHours}+ ساعت</div></div>`).join('')}
    </div>
    <h3 style="margin-bottom:10px;">جدول برترین‌ها</h3>
    <div class="card">
      ${lb.length === 0 ? '<p style="color:var(--text-sec);text-align:center;">هنوز کاربری در جدول نیست</p>' : lb.map((u) => `<div style="display:flex;justify-content:space-between;padding:10px 0;border-bottom:1px solid var(--border);"><span>#${u.position} ${u.displayName} (${u.rankIcon} ${u.rankName})</span><b>${u.totalHours} ساعت</b></div>`).join('')}
    </div>
  `;
}

async function renderPlans(main) {
  main.innerHTML = `<div class="card">در حال بارگذاری...</div>`;
  const res = await api('GET', '/api/v1/plans');
  const plans = res.data || [];
  main.innerHTML = `
    <h3 style="margin-bottom:12px;">پلن‌های اشتراک هم‌فیلم</h3>
    <div class="grid-3">
      ${plans.map((p) => `
        <div class="card" style="${p.type === 'gold' ? 'border-color:var(--gold);' : ''}">
          <h3 style="color:${p.type === 'gold' ? 'var(--gold)' : 'var(--text)'};">${p.name}</h3>
          <div style="font-size:20px;font-weight:900;color:var(--emerald);margin:8px 0;">${p.priceFormatted} تومان</div>
          <p style="font-size:12px;color:var(--text-sec);margin-bottom:12px;">${p.description}</p>
          <ul style="list-style:none;margin-bottom:16px;font-size:13px;">
            ${(p.features || []).map((f) => `<li>✓ ${f}</li>`).join('')}
          </ul>
          <button class="btn ${p.type === 'gold' ? 'btn-gold' : 'btn-indigo'}" style="width:100%;" data-buy="${p.id}">فعال‌سازی اشتراک</button>
        </div>
      `).join('')}
    </div>
  `;
  document.querySelectorAll('[data-buy]').forEach((b) => {
    b.onclick = async () => {
      const r = await api('POST', '/api/v1/plans/purchase', { planId: b.dataset.buy });
      toast(r.message || 'اشتراک فعال شد');
      await refreshMeta();
      render();
    };
  });
}

function renderProfile(main) {
  main.innerHTML = `
    <div class="card" style="max-width:520px;margin:0 auto;">
      <div style="text-align:center;margin-bottom:18px;">
        <img src="${state.avatar}" style="width:84px;height:84px;border-radius:50%;border:2px solid var(--gold);" />
        <h2 style="margin-top:8px;">${state.user.name || 'کاربر'}</h2>
        <p style="color:var(--text-sec);font-size:13px;">${state.user.phone || state.user.username}</p>
      </div>
      <div style="display:flex;gap:8px;margin-bottom:18px;">
        <input class="input" id="prof-name" value="${state.user.name || ''}" placeholder="نام نمایشی جدید" />
        <button class="btn btn-gold" id="save-name">ذخیره</button>
      </div>
      <h4 style="margin-bottom:8px;">انتخاب آواتار</h4>
      <div class="avatar-grid" style="margin-bottom:20px;">
        ${AVATARS.map((a) => `<img src="${a}" class="avatar-item ${state.avatar === a ? 'active' : ''}" data-av="${a}" />`).join('')}
      </div>
      <button class="btn btn-danger" style="width:100%;" id="btn-logout">خروج از حساب کاربری</button>
    </div>
  `;
  document.getElementById('save-name').onclick = async () => {
    const name = document.getElementById('prof-name').value.trim();
    if (!name) return;
    const r = await api('PUT', '/api/v1/user', { name });
    if (r.status === 'success') { state.user.name = name; toast('نام بروزرسانی شد'); render(); }
  };
  document.querySelectorAll('[data-av]').forEach((img) => {
    img.onclick = () => { state.avatar = img.dataset.av; localStorage.setItem('hf_avatar', state.avatar); render(); };
  });
  document.getElementById('btn-logout').onclick = () => {
    state.token = '';
    state.user = null;
    localStorage.removeItem('hf_token');
    render();
  };
}

init();
