/// Lightweight, zero-dependency Guest Companion (`/`) and TV Stage (`/stage`) HTML bundles.
class EmbeddedWebPages {
  static const String guestHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Guido's Jukebox — Guest Remote</title>
  <style>
    :root {
      --bg: #111214;
      --surface: #181A1D;
      --raised: #212428;
      --border: #2B2F36;
      --text: #F2F3F5;
      --muted: #9EA4AE;
      --accent: #F05A28;
      --ok: #34B37E;
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      padding-bottom: 40px;
    }
    header {
      position: sticky;
      top: 0;
      z-index: 20;
      background: var(--surface);
      border-bottom: 1px solid var(--border);
      padding: 12px 16px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
    }
    header h1 { margin: 0; font-size: 16px; letter-spacing: -0.02em; }
    .guest-chip {
      background: var(--raised);
      border: 1px solid var(--border);
      color: var(--text);
      border-radius: 8px;
      padding: 6px 10px;
      font-size: 12px;
      cursor: pointer;
    }
    main { max-width: 680px; margin: 0 auto; padding: 14px 16px; display: flex; flex-direction: column; gap: 16px; }
    .card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 14px;
    }
    .np-wrap { display: flex; gap: 12px; align-items: center; }
    .cover {
      width: 56px; height: 56px; border-radius: 8px;
      background: var(--raised); border: 1px solid var(--border);
      object-fit: cover; flex-shrink: 0;
    }
    .np-title { font-weight: 700; font-size: 15px; }
    .np-sub { font-size: 12.5px; color: var(--muted); margin-top: 2px; }
    .tabs { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; }
    .tab {
      background: var(--surface); border: 1px solid var(--border); color: var(--muted);
      padding: 9px; border-radius: 9px; font-weight: 600; font-size: 13px; cursor: pointer;
    }
    .tab.active { background: var(--accent); border-color: var(--accent); color: #fff; }
    .search-input {
      width: 100%; background: var(--raised); border: 1px solid var(--border);
      color: var(--text); padding: 10px 12px; border-radius: 9px; font-size: 14px;
      margin-bottom: 10px;
    }
    .list { display: flex; flex-direction: column; gap: 8px; }
    .row {
      background: var(--raised); border: 1px solid var(--border);
      border-radius: 9px; padding: 10px 12px;
      display: flex; justify-content: space-between; align-items: center; gap: 10px;
    }
    .row-info { min-width: 0; }
    .row-title { font-weight: 600; font-size: 13.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .row-sub { font-size: 11.5px; color: var(--muted); margin-top: 2px; }
    .btn {
      background: var(--surface); border: 1px solid var(--border); color: var(--text);
      padding: 7px 11px; border-radius: 7px; font-size: 12px; font-weight: 600; cursor: pointer; flex-shrink: 0;
    }
    .btn.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
    .btn.voted { border-color: var(--accent); color: var(--accent); }
    .toast {
      position: fixed; bottom: 16px; left: 50%; transform: translateX(-50%);
      background: var(--raised); border: 1px solid var(--accent); color: var(--text);
      padding: 9px 14px; border-radius: 9px; font-size: 12.5px; display: none; z-index: 40;
    }
    .modal-backdrop {
      position: fixed; inset: 0; background: rgba(0, 0, 0, 0.72);
      display: flex; align-items: center; justify-content: center;
      padding: 16px; z-index: 60;
    }
    .modal-card {
      width: 100%; max-width: 380px; background: var(--surface);
      border: 1px solid var(--border); border-radius: 14px; padding: 18px;
      display: flex; flex-direction: column; gap: 12px;
    }
    .modal-title { margin: 0; font-size: 17px; font-weight: 700; letter-spacing: -0.02em; }
    .modal-sub { margin: 0; font-size: 13px; color: var(--muted); line-height: 1.4; }
    .modal-actions { display: flex; justify-content: flex-end; gap: 8px; }
    .hidden { display: none; }
  </style>
</head>
<body>
  <header>
    <h1>Guido's Jukebox</h1>
    <button class="guest-chip" id="guestBtn">Guest</button>
  </header>
  <main>
    <section class="card np-wrap">
      <img id="npArt" class="cover" alt="" />
      <div style="min-width:0;">
        <div style="font-size:11px;color:var(--accent);font-weight:700;text-transform:uppercase;">Now Playing</div>
        <div class="np-title" id="npTitle">Nothing playing yet</div>
        <div class="np-sub" id="npSub">Pick a song below to start the party</div>
      </div>
    </section>

    <div class="tabs">
      <button class="tab active" data-view="queue">Up Next</button>
      <button class="tab" data-view="library">Add Song</button>
      <button class="tab" data-view="upload">Upload</button>
    </div>

    <section id="view-queue" class="card">
      <div class="list" id="queueList"></div>
    </section>

    <section id="view-library" class="card hidden">
      <input id="searchBox" class="search-input" type="search" placeholder="Search title, artist, album..." />
      <div class="list" id="searchList"></div>
    </section>

    <section id="view-upload" class="card hidden">
      <p style="margin-top:0;font-size:13px;color:var(--muted);">
        Upload an audio file (MP3, FLAC, M4A, OGG, WAV &mdash; max 50 MB) straight into the jukebox queue.
      </p>
      <input id="fileInput" type="file" accept=".mp3,.flac,.m4a,.aac,.ogg,.opus,.wav,audio/*" style="width:100%;margin-bottom:12px;" />
      <button class="btn primary" id="uploadBtn" style="width:100%;padding:10px;">Upload &amp; Queue</button>
      <div id="uploadStatus" style="margin-top:10px;font-size:12px;color:var(--muted);"></div>
    </section>
  </main>
  <div class="toast" id="toast"></div>
  <div class="modal-backdrop hidden" id="nameModal" role="dialog" aria-modal="true" aria-labelledby="nameModalTitle">
    <form class="modal-card" id="nameForm">
      <h2 class="modal-title" id="nameModalTitle">What's your name?</h2>
      <p class="modal-sub" id="nameModalSub">Your name appears next to songs you add to the jukebox queue.</p>
      <input id="nameInput" class="search-input" style="margin-bottom:0;" type="text" maxlength="24" autocomplete="nickname" placeholder="e.g. Alex" />
      <div class="modal-actions">
        <button type="button" class="btn" id="nameCancelBtn">Skip</button>
        <button type="submit" class="btn primary" id="nameSaveBtn">Join the Party</button>
      </div>
    </form>
  </div>

  <script>
    const guestIdKey = 'gj_guest_id';
    const guestNameKey = 'gj_guest_name';
    const guestNameSetKey = 'gj_guest_name_set';
    let guestId = localStorage.getItem(guestIdKey);
    if (!guestId) {
      guestId = 'g_' + Math.random().toString(36).slice(2, 10);
      localStorage.setItem(guestIdKey, guestId);
    }
    let guestName = localStorage.getItem(guestNameKey) || 'Guest-' + guestId.slice(2, 6).toUpperCase();
    const guestBtn = document.getElementById('guestBtn');
    const nameModal = document.getElementById('nameModal');
    const nameForm = document.getElementById('nameForm');
    const nameInput = document.getElementById('nameInput');
    const nameModalTitle = document.getElementById('nameModalTitle');
    const nameModalSub = document.getElementById('nameModalSub');
    const nameCancelBtn = document.getElementById('nameCancelBtn');
    const nameSaveBtn = document.getElementById('nameSaveBtn');
    let isFirstNamePrompt = false;
    guestBtn.textContent = guestName;

    function openNameModal(firstStart) {
      isFirstNamePrompt = !!firstStart;
      nameModalTitle.textContent = firstStart ? "Welcome! What's your name?" : 'Change Display Name';
      nameModalSub.textContent = firstStart
        ? 'Enter your name so everyone knows who queued each song.'
        : 'Existing songs you added to the queue will update immediately.';
      nameCancelBtn.textContent = firstStart ? 'Skip' : 'Cancel';
      nameSaveBtn.textContent = firstStart ? 'Join the Party' : 'Save Name';
      nameInput.value = firstStart && !localStorage.getItem(guestNameSetKey) ? '' : guestName;
      nameModal.classList.remove('hidden');
      setTimeout(() => nameInput.focus(), 40);
    }

    function closeNameModal() {
      nameModal.classList.add('hidden');
    }

    guestBtn.onclick = () => openNameModal(false);
    nameCancelBtn.onclick = () => {
      if (isFirstNamePrompt) {
        localStorage.setItem(guestNameSetKey, '1');
        localStorage.setItem(guestNameKey, guestName);
      }
      closeNameModal();
    };
    nameModal.addEventListener('click', (ev) => {
      if (ev.target === nameModal && !isFirstNamePrompt) closeNameModal();
    });

    nameForm.addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const raw = nameInput.value.trim().slice(0, 24);
      if (!raw) {
        nameInput.focus();
        return;
      }
      guestName = raw;
      localStorage.setItem(guestNameKey, guestName);
      localStorage.setItem(guestNameSetKey, '1');
      guestBtn.textContent = guestName;
      closeNameModal();
      try {
        const res = await fetch('/api/guest/name', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ guestId, guestName })
        });
        const data = await res.json();
        const count = data.updatedCount || 0;
        if (count > 0) {
          showToast('Name updated — ' + count + ' queued song(s) updated');
        } else {
          showToast('Hi, ' + guestName + '!');
        }
      } catch (_) {
        showToast('Saved locally as ' + guestName);
      }
      refreshState();
    });

    function showToast(msg) {
      const el = document.getElementById('toast');
      el.textContent = msg;
      el.style.display = 'block';
      clearTimeout(window._t);
      window._t = setTimeout(() => el.style.display = 'none', 2600);
    }

    document.querySelectorAll('.tab').forEach(btn => {
      btn.onclick = () => {
        document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
        ['queue', 'library', 'upload'].forEach(v => {
          document.getElementById('view-' + v).classList.toggle('hidden', v !== btn.dataset.view);
        });
        if (btn.dataset.view === 'library') runSearch();
      };
    });

    async function refreshState() {
      const res = await fetch('/api/queue?guestId=' + encodeURIComponent(guestId));
      const data = await res.json();
      const np = data.currentTrack;
      document.getElementById('npTitle').textContent = np ? np.title : 'Nothing playing yet';
      document.getElementById('npSub').textContent = np ? (np.artist + (data.requestedBy ? ' • ' + data.requestedBy : '')) : 'Pick a song to start';
      const art = document.getElementById('npArt');
      if (np && np.hasArtwork) {
        art.src = '/api/artwork/' + encodeURIComponent(np.id);
        art.style.visibility = 'visible';
      } else {
        art.style.visibility = 'hidden';
      }

      const qList = document.getElementById('queueList');
      const queue = data.queue || [];
      if (queue.length === 0) {
        qList.innerHTML = '<div style="font-size:13px;color:var(--muted);">Queue is empty — add a song!</div>';
      } else {
        qList.innerHTML = queue.map((e, i) => `
          <div class="row">
            <div class="row-info">
              <div class="row-title">${i + 1}. ${esc(e.track.title)}</div>
              <div class="row-sub">${esc(e.track.artist)} • ${esc(e.guestName)} (R${e.roundIndex})</div>
            </div>
            <button class="btn ${e.hasVoted ? 'voted' : ''}" onclick="vote('${e.id}')">&#9650; ${e.voteScore}</button>
          </div>
        `).join('');
      }
    }

    async function runSearch() {
      const q = document.getElementById('searchBox').value;
      const res = await fetch('/api/library/search?q=' + encodeURIComponent(q));
      const data = await res.json();
      const list = document.getElementById('searchList');
      const tracks = data.tracks || [];
      if (tracks.length === 0) {
        list.innerHTML = '<div style="font-size:13px;color:var(--muted);">No matching tracks found.</div>';
        return;
      }
      list.innerHTML = tracks.map(t => `
        <div class="row">
          <div class="row-info">
            <div class="row-title">${esc(t.title)}</div>
            <div class="row-sub">${esc(t.artist)}${t.album ? ' • ' + esc(t.album) : ''}</div>
          </div>
          <button class="btn primary" onclick="enqueue('${t.id}')">Queue</button>
        </div>
      `).join('');
    }

    window.enqueue = async (trackId) => {
      const res = await fetch('/api/queue', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ trackId, guestId, guestName })
      });
      const data = await res.json();
      showToast(data.accepted ? 'Added to queue!' : (data.error || 'Could not queue'));
      refreshState();
    };

    window.vote = async (entryId) => {
      await fetch('/api/queue/' + encodeURIComponent(entryId) + '/vote', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ guestId })
      });
      refreshState();
    };

    let searchTimer;
    document.getElementById('searchBox').addEventListener('input', () => {
      clearTimeout(searchTimer);
      searchTimer = setTimeout(runSearch, 180);
    });

    document.getElementById('uploadBtn').onclick = async () => {
      const input = document.getElementById('fileInput');
      const status = document.getElementById('uploadStatus');
      if (!input.files || !input.files[0]) {
        status.textContent = 'Select an audio file first.';
        return;
      }
      const file = input.files[0];
      status.textContent = 'Uploading ' + file.name + '...';
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: {
          'X-File-Name': encodeURIComponent(file.name),
          'X-Guest-Id': encodeURIComponent(guestId),
          'X-Guest-Name': encodeURIComponent(guestName)
        },
        body: file
      });
      const data = await res.json();
      if (res.ok && data.accepted) {
        status.textContent = 'Uploaded & queued: ' + data.title;
        input.value = '';
        refreshState();
      } else {
        status.textContent = data.error || 'Upload failed.';
      }
    };

    function esc(s) {
      return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    }

    function connectWs() {
      const proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
      const ws = new WebSocket(proto + location.host + '/ws/guest');
      ws.onmessage = () => refreshState();
      ws.onclose = () => setTimeout(connectWs, 2500);
    }

    refreshState();
    connectWs();
    if (!localStorage.getItem(guestNameSetKey)) {
      openNameModal(true);
    }
  </script>
</body>
</html>''';

  static const String stageHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Guido's Jukebox — Stage View</title>
  <style>
    * { box-sizing: border-box; }
    html, body {
      margin: 0; padding: 0; width: 100%; height: 100%;
      background: #111214; color: #F2F3F5; overflow: hidden;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    canvas { position: fixed; inset: 0; width: 100%; height: 100%; opacity: 0.85; }
    .hud {
      position: relative; z-index: 2; height: 100%;
      display: flex; flex-direction: column; justify-content: space-between;
      padding: 36px 48px;
    }
    .top { display: flex; justify-content: space-between; align-items: center; }
    .np { display: flex; align-items: center; gap: 18px; }
    .art { width: 84px; height: 84px; border-radius: 10px; border: 1px solid #2B2F36; object-fit: cover; background: #181A1D; }
    .title { font-size: 28px; font-weight: 700; letter-spacing: -0.02em; }
    .artist { font-size: 16px; color: #9EA4AE; margin-top: 4px; }
    .lyrics {
      text-align: center; max-width: 900px; margin: 0 auto;
      display: flex; flex-direction: column; gap: 14px;
    }
    .l-prev, .l-next { font-size: 22px; color: #666D77; }
    .l-active { font-size: 40px; font-weight: 700; color: #F2F3F5; line-height: 1.25; }
    .footer { display: flex; justify-content: space-between; font-size: 14px; color: #9EA4AE; }
  </style>
</head>
<body>
  <canvas id="c"></canvas>
  <div class="hud">
    <div class="top">
      <div class="np">
        <img id="art" class="art" alt="" />
        <div>
          <div class="title" id="title">Guido's Jukebox</div>
          <div class="artist" id="artist">Stage Display Ready</div>
        </div>
      </div>
      <div id="nextUp" style="font-size:14px;color:#9EA4AE;"></div>
    </div>
    <div class="lyrics">
      <div class="l-prev" id="lPrev"></div>
      <div class="l-active" id="lActive">Waiting for music...</div>
      <div class="l-next" id="lNext"></div>
    </div>
    <div class="footer">
      <span>Guido's Jukebox &bull; Stage View</span>
      <span id="clock">00:00</span>
    </div>
  </div>
  <script>
    const canvas = document.getElementById('c');
    const ctx = canvas.getContext('2d');
    let bands = new Array(24).fill(0);
    let lyrics = [];
    let currentPosMs = 0;

    function resize() { canvas.width = window.innerWidth; canvas.height = window.innerHeight; }
    window.onresize = resize;
    resize();

    function draw() {
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      const w = canvas.width, h = canvas.height;
      const bw = (w - 96) / 24;
      for (let i = 0; i < 24; i++) {
        const amp = (bands[i] || 0) / 255;
        const bh = Math.max(4, amp * h * 0.42);
        ctx.fillStyle = i % 6 === 0 ? 'rgba(224,164,75,0.28)' : 'rgba(240,90,40,0.34)';
        ctx.fillRect(48 + i * bw + 3, h - bh, bw - 6, bh);
      }
      requestAnimationFrame(draw);
    }
    draw();

    function updateLyricsView() {
      if (!lyrics.length) return;
      let idx = -1;
      for (let i = 0; i < lyrics.length; i++) {
        if (lyrics[i].timeMs <= currentPosMs) idx = i; else break;
      }
      document.getElementById('lPrev').textContent = idx > 0 ? lyrics[idx - 1].text : '';
      document.getElementById('lActive').textContent = idx >= 0 ? lyrics[idx].text : (lyrics[0]?.text || '');
      document.getElementById('lNext').textContent = idx + 1 < lyrics.length ? lyrics[idx + 1].text : '';
    }

    function connect() {
      const proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
      const ws = new WebSocket(proto + location.host + '/ws/stage');
      ws.onmessage = (ev) => {
        const msg = JSON.parse(ev.data);
        if (msg.type === 'fft') {
          bands = msg.bands || bands;
          currentPosMs = msg.positionMs || 0;
          const s = Math.floor(currentPosMs / 1000);
          document.getElementById('clock').textContent =
            String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
          updateLyricsView();
        } else if (msg.type === 'state') {
          const np = msg.currentTrack;
          document.getElementById('title').textContent = np ? np.title : "Guido's Jukebox";
          document.getElementById('artist').textContent = np ? np.artist : 'Waiting for tracks';
          const art = document.getElementById('art');
          if (np && np.hasArtwork) {
            art.src = '/api/artwork/' + encodeURIComponent(np.id);
            art.style.visibility = 'visible';
          } else {
            art.style.visibility = 'hidden';
          }
          document.getElementById('nextUp').textContent = msg.nextTrack ? ('Next: ' + msg.nextTrack.title) : '';
          lyrics = msg.lyrics || [];
          if (!lyrics.length) {
            document.getElementById('lPrev').textContent = '';
            document.getElementById('lActive').textContent = np ? np.title : 'Waiting for music...';
            document.getElementById('lNext').textContent = np ? np.artist : '';
          } else {
            updateLyricsView();
          }
        }
      };
      ws.onclose = () => setTimeout(connect, 2500);
    }
    connect();
  </script>
</body>
</html>''';
}
