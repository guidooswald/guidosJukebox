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
    html, body {
      margin: 0;
      padding: 0;
      height: 100vh;
      height: 100dvh;
      overflow: hidden;
      background: var(--bg);
      color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      display: flex;
      flex-direction: column;
    }
    .top-dock {
      flex-shrink: 0;
      background: var(--bg);
      border-bottom: 1px solid var(--border);
      z-index: 20;
    }
    header {
      background: var(--surface);
      border-bottom: 1px solid var(--border);
      padding: 10px 16px;
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 10px;
    }
    header h1 { margin: 0; font-size: 16px; letter-spacing: -0.02em; }
    .header-actions {
      display: flex;
      align-items: center;
      gap: 8px;
      flex-shrink: 0;
    }
    .reload-btn {
      background: var(--raised);
      border: 1px solid var(--border);
      color: var(--text);
      border-radius: 8px;
      padding: 6px 10px;
      font-size: 12px;
      font-weight: 600;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      gap: 5px;
    }
    .reload-btn:hover { border-color: var(--accent); color: var(--accent); }
    .reload-btn:disabled { opacity: 0.55; cursor: wait; }
    @keyframes spin {
      from { transform: rotate(0deg); }
      to { transform: rotate(360deg); }
    }
    .reload-btn.spinning svg { animation: spin 0.7s linear infinite; }
    .guest-chip {
      background: var(--raised);
      border: 1px solid var(--border);
      color: var(--text);
      border-radius: 8px;
      padding: 6px 10px;
      font-size: 12px;
      cursor: pointer;
    }
    .dock-inner {
      max-width: 680px;
      margin: 0 auto;
      padding: 10px 16px 12px;
      display: flex;
      flex-direction: column;
      gap: 10px;
    }
    .views-scroll {
      flex: 1;
      min-height: 0;
      overflow-y: auto;
      -webkit-overflow-scrolling: touch;
    }
    .views-inner {
      max-width: 680px;
      margin: 0 auto;
      padding: 12px 16px 32px;
    }
    .card {
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 12px 14px;
    }
    .np-wrap { display: flex; gap: 12px; align-items: center; }
    .cover {
      width: 50px; height: 50px; border-radius: 8px;
      background: var(--raised); border: 1px solid var(--border);
      object-fit: cover; flex-shrink: 0;
    }
    .np-title {
      font-weight: 700; font-size: 14.5px;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .np-sub {
      font-size: 12px; color: var(--muted); margin-top: 2px;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .tabs { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; }
    .tab {
      background: var(--surface); border: 1px solid var(--border); color: var(--muted);
      padding: 9px 6px; border-radius: 9px; font-weight: 600; font-size: 13px; cursor: pointer;
    }
    .tab.active { background: var(--accent); border-color: var(--accent); color: #fff; }
    .search-wrap {
      position: sticky;
      top: 0;
      background: var(--surface);
      padding-bottom: 10px;
      z-index: 15;
    }
    .search-bar-row {
      position: relative;
      display: flex;
      align-items: stretch;
      gap: 8px;
    }
    .search-input {
      width: 100%; background: var(--raised); border: 1px solid var(--border);
      color: var(--text); padding: 10px 12px; border-radius: 9px; font-size: 14px;
      margin-bottom: 0;
    }
    .search-bar-row .search-input {
      flex: 1;
      min-width: 0;
    }
    .genre-btn {
      width: 40px;
      flex-shrink: 0;
      background: var(--raised);
      border: 1px solid var(--border);
      color: var(--muted);
      border-radius: 9px;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      cursor: pointer;
      position: relative;
      padding: 0;
    }
    .genre-btn:hover {
      border-color: var(--accent);
      color: var(--text);
    }
    .genre-btn.active {
      border-color: var(--accent);
      color: var(--accent);
      background: rgba(240, 90, 40, 0.14);
    }
    .genre-btn.active::after {
      content: '';
      position: absolute;
      top: 6px;
      right: 6px;
      width: 6px;
      height: 6px;
      border-radius: 50%;
      background: var(--accent);
    }
    .genre-popover {
      position: absolute;
      right: 0;
      top: calc(100% + 6px);
      width: min(280px, 100%);
      max-height: min(340px, 55vh);
      background: var(--surface);
      border: 1px solid var(--border);
      border-radius: 10px;
      box-shadow: 0 10px 28px rgba(0, 0, 0, 0.5);
      display: flex;
      flex-direction: column;
      overflow: hidden;
      z-index: 30;
    }
    .genre-popover-head {
      padding: 8px;
      border-bottom: 1px solid var(--border);
      flex-shrink: 0;
    }
    .genre-quick-input {
      padding: 7px 9px;
      font-size: 12.5px;
    }
    .genre-options {
      overflow-y: auto;
      padding: 4px;
      display: flex;
      flex-direction: column;
      gap: 2px;
    }
    .genre-opt {
      width: 100%;
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 8px;
      padding: 7px 9px;
      border-radius: 7px;
      border: 1px solid transparent;
      background: transparent;
      color: var(--text);
      font-size: 12.5px;
      text-align: left;
      cursor: pointer;
    }
    .genre-opt:hover {
      background: var(--raised);
    }
    .genre-opt.selected {
      background: rgba(240, 90, 40, 0.16);
      border-color: rgba(240, 90, 40, 0.45);
      color: var(--accent);
      font-weight: 600;
    }
    .genre-opt-name {
      min-width: 0;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
    }
    .genre-opt-count {
      font-size: 11px;
      color: var(--muted);
      flex-shrink: 0;
    }
    .genre-opt-empty {
      padding: 10px 9px;
      font-size: 12px;
      color: var(--muted);
    }
    .genre-active-bar {
      display: flex;
      align-items: center;
      margin-top: 8px;
    }
    .genre-chip {
      display: inline-flex;
      align-items: center;
      gap: 6px;
      max-width: 100%;
      background: rgba(240, 90, 40, 0.14);
      border: 1px solid rgba(240, 90, 40, 0.45);
      color: var(--accent);
      border-radius: 999px;
      padding: 3px 6px 3px 10px;
      font-size: 12px;
      font-weight: 600;
    }
    .genre-chip > span {
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
    }
    .genre-clear-btn {
      width: 18px;
      height: 18px;
      border: none;
      border-radius: 50%;
      background: rgba(240, 90, 40, 0.22);
      color: var(--accent);
      font-size: 13px;
      line-height: 1;
      padding: 0;
      cursor: pointer;
      display: inline-flex;
      align-items: center;
      justify-content: center;
      flex-shrink: 0;
    }
    .genre-clear-btn:hover {
      background: var(--accent);
      color: #fff;
    }
    .list { display: flex; flex-direction: column; gap: 8px; }
    .row {
      background: var(--raised); border: 1px solid var(--border);
      border-radius: 9px; padding: 10px 12px;
      display: flex; justify-content: space-between; align-items: center; gap: 10px;
      transition: border-color 350ms ease, background-color 350ms ease;
      will-change: transform;
    }
    .row.row-promoted {
      border-color: var(--accent);
      background: rgba(240, 90, 40, 0.16);
      position: relative;
      z-index: 2;
    }
    .lock-badge {
      background: var(--surface);
      border: 1px solid rgba(240, 90, 40, 0.55);
      color: var(--accent);
      padding: 6px 9px;
      border-radius: 7px;
      font-size: 11px;
      font-weight: 700;
      letter-spacing: 0.03em;
      white-space: nowrap;
      flex-shrink: 0;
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
    .btn:disabled { opacity: 0.42; cursor: not-allowed; }
    .show-more-btn { width: 100%; padding: 10px 14px; margin-top: 4px; text-align: center; }
    .toast {
      position: fixed; bottom: 16px; left: 50%; transform: translateX(-50%);
      background: var(--raised); border: 1px solid var(--accent); color: var(--text);
      padding: 9px 14px; border-radius: 9px; font-size: 12.5px; display: none; z-index: 40;
      max-width: calc(100vw - 32px); text-align: center;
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
    .hidden { display: none !important; }
  </style>
</head>
<body>
  <div class="top-dock">
    <header>
      <h1>Guido's Jukebox</h1>
      <div class="header-actions">
        <button class="reload-btn" id="reloadBtn" type="button" title="Reload now playing, queue &amp; library" aria-label="Reload">
          <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
            <path d="M21 12a9 9 0 1 1-2.64-6.36"/>
            <polyline points="21 3 21 9 15 9"/>
          </svg>
          <span>Reload</span>
        </button>
        <button class="guest-chip" id="guestBtn">Guest</button>
      </div>
    </header>
    <div class="dock-inner">
      <section class="card np-wrap">
        <img id="npArt" class="cover" alt="" />
        <div style="min-width:0;flex:1;">
          <div style="font-size:10.5px;color:var(--accent);font-weight:700;text-transform:uppercase;letter-spacing:0.04em;">Now Playing</div>
          <div class="np-title" id="npTitle">Nothing playing yet</div>
          <div class="np-sub" id="npSub">Pick a song below to start the party</div>
        </div>
      </section>
      <div class="tabs">
        <button class="tab active" data-view="queue">Up Next</button>
        <button class="tab" data-view="library">Add Song</button>
        <button class="tab" data-view="upload">Upload</button>
      </div>
    </div>
  </div>

  <div class="views-scroll" id="viewsScroll">
    <div class="views-inner">
      <section id="view-queue" class="card">
        <div class="list" id="queueList"></div>
      </section>

      <section id="view-library" class="card hidden">
        <div class="search-wrap">
          <div class="search-bar-row">
            <input id="searchBox" class="search-input" type="search" placeholder="Search title, artist, album..." />
            <button id="genreFilterBtn" class="genre-btn" type="button" title="Filter by genre" aria-label="Filter by genre" aria-haspopup="listbox" aria-expanded="false">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                <polygon points="22 3 2 3 10 12.46 10 19 14 21 14 12.46 22 3"/>
              </svg>
            </button>
            <div id="genrePopover" class="genre-popover hidden" role="listbox" aria-label="Filter by genre">
              <div class="genre-popover-head">
                <input id="genreQuickFilter" class="search-input genre-quick-input" type="search" placeholder="Filter genres..." autocomplete="off" />
              </div>
              <div id="genreOptions" class="genre-options"></div>
            </div>
          </div>
          <div id="genreActiveBar" class="genre-active-bar hidden">
            <span class="genre-chip">
              <span id="genreActiveLabel"></span>
              <button id="genreClearBtn" class="genre-clear-btn" type="button" title="Clear genre filter" aria-label="Clear genre filter">&times;</button>
            </span>
          </div>
        </div>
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
    </div>
  </div>

  <div class="toast" id="toast"></div>
  <div class="modal-backdrop hidden" id="nameModal" role="dialog" aria-modal="true" aria-labelledby="nameModalTitle">
    <form class="modal-card" id="nameForm">
      <h2 class="modal-title" id="nameModalTitle">What's your name?</h2>
      <p class="modal-sub" id="nameModalSub">Your name appears next to songs you add to the jukebox queue.</p>
      <input id="nameInput" class="search-input" type="text" maxlength="24" autocomplete="nickname" placeholder="e.g. Alex" />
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
      window._t = setTimeout(() => el.style.display = 'none', 3600);
    }

    document.querySelectorAll('.tab').forEach(btn => {
      btn.onclick = () => {
        document.querySelectorAll('.tab').forEach(b => b.classList.remove('active'));
        btn.classList.add('active');
        ['queue', 'library', 'upload'].forEach(v => {
          document.getElementById('view-' + v).classList.toggle('hidden', v !== btn.dataset.view);
        });
        document.getElementById('viewsScroll').scrollTop = 0;
        if (btn.dataset.view === 'library') {
          runSearch();
          if (!genresLoaded) loadGenres(false);
        }
      };
    });

    let lastQueueSig = '';
    function renderQueueAnimated(qList, queue) {
      const sig = queue.map(e => `${e.id}:${e.voteScore}:${e.hasVoted ? 1 : 0}:${e.isOwn ? 1 : 0}:${e.isLockedNext ? 1 : 0}:${e.guestName}`).join('|');
      if (sig === lastQueueSig) return;
      lastQueueSig = sig;

      if (queue.length === 0) {
        qList.innerHTML = '<div style="font-size:13px;color:var(--muted);">Queue is empty — add a song!</div>';
        return;
      }

      // 1. Capture old positions (FLIP First)
      const prevMeta = new Map();
      qList.querySelectorAll('.row[data-id]').forEach(el => {
        prevMeta.set(el.dataset.id, {
          top: el.getBoundingClientRect().top,
          idx: Number(el.dataset.idx),
        });
      });

      // 2. Render updated order
      qList.innerHTML = queue.map((e, i) => `
        <div class="row" data-id="${esc(e.id)}" data-idx="${i}">
          <div class="row-info">
            <div class="row-title">${i + 1}. ${esc(e.track.title)}</div>
            <div class="row-sub">${esc(e.track.artist)} • ${esc(e.guestName)} (R${e.roundIndex})</div>
          </div>
          ${e.isLockedNext
            ? '<span class="lock-badge" title="Locked as next song — upvotes move songs up to #2 max">&#128274; Next</span>'
            : `<button class="btn ${e.hasVoted ? 'voted' : ''}" ${e.isOwn ? 'disabled title="Your song (cannot self-upvote)"' : `onclick="vote('${e.id}')"`}>&#9650; ${e.voteScore}</button>`}
        </div>
      `).join('');

      // 3. Invert & Play smoothly for rows whose position changed
      const moving = [];
      qList.querySelectorAll('.row[data-id]').forEach(el => {
        const old = prevMeta.get(el.dataset.id);
        if (!old) return;
        const newTop = el.getBoundingClientRect().top;
        const dy = old.top - newTop;
        const newIdx = Number(el.dataset.idx);
        if (Math.abs(dy) > 1) {
          el.style.transition = 'none';
          el.style.transform = `translateY(${dy}px)`;
          if (newIdx < old.idx) {
            el.classList.add('row-promoted');
          }
          moving.push(el);
        }
      });

      if (moving.length > 0) {
        // Force reflow so starting transform commits before transitioning to 0.
        void qList.offsetHeight;
        requestAnimationFrame(() => {
          moving.forEach(el => {
            el.style.transition = 'transform 360ms cubic-bezier(0.22, 1, 0.36, 1), border-color 350ms ease, background-color 350ms ease';
            el.style.transform = 'translateY(0)';
          });
          setTimeout(() => {
            moving.forEach(el => {
              el.classList.remove('row-promoted');
              el.style.transition = '';
              el.style.transform = '';
            });
          }, 650);
        });
      }
    }

    async function refreshState(forceArtworkBust = false) {
      const res = await fetch('/api/queue?guestId=' + encodeURIComponent(guestId));
      if (!res.ok) throw new Error('HTTP ' + res.status);
      const data = await res.json();
      const np = data.currentTrack;
      document.getElementById('npTitle').textContent = np ? np.title : 'Nothing playing yet';
      document.getElementById('npSub').textContent = np ? (np.artist + (data.requestedBy ? ' • ' + data.requestedBy : '')) : 'Pick a song to start';
      const art = document.getElementById('npArt');
      if (np && np.hasArtwork) {
        const key = forceArtworkBust ? (String(np.artworkKey || '') + '_' + Date.now()) : (np.artworkKey || '');
        art.src = '/api/artwork/' + encodeURIComponent(np.id) + '?v=' + encodeURIComponent(key);
        art.style.visibility = 'visible';
      } else {
        art.style.visibility = 'hidden';
      }

      renderQueueAnimated(document.getElementById('queueList'), data.queue || []);
    }

    let searchTracks = [];
    let searchHasMore = false;
    let searchTotal = 0;
    let searchLoading = false;
    let searchQuery = '';
    const SEARCH_PAGE_SIZE = 80;

    let availableGenres = [];
    let genresLoaded = false;
    let genresLoading = false;
    let selectedGenre = '';

    const genreFilterBtn = document.getElementById('genreFilterBtn');
    const genrePopover = document.getElementById('genrePopover');
    const genreQuickFilter = document.getElementById('genreQuickFilter');
    const genreOptions = document.getElementById('genreOptions');
    const genreActiveBar = document.getElementById('genreActiveBar');
    const genreActiveLabel = document.getElementById('genreActiveLabel');
    const genreClearBtn = document.getElementById('genreClearBtn');

    function closeGenrePopover() {
      genrePopover.classList.add('hidden');
      genreFilterBtn.setAttribute('aria-expanded', 'false');
    }

    function openGenrePopover() {
      genreQuickFilter.value = '';
      renderGenreOptions();
      genrePopover.classList.remove('hidden');
      genreFilterBtn.setAttribute('aria-expanded', 'true');
      if (!genresLoaded) loadGenres(false);
    }

    function updateGenreUi() {
      const hasGenre = !!selectedGenre;
      genreFilterBtn.classList.toggle('active', hasGenre);
      genreFilterBtn.title = hasGenre
        ? ('Genre: ' + selectedGenre + ' — click to change')
        : 'Filter by genre';
      genreActiveBar.classList.toggle('hidden', !hasGenre);
      genreActiveLabel.textContent = hasGenre ? ('Genre: ' + selectedGenre) : '';
    }

    function renderGenreOptions() {
      if (genresLoading && !genresLoaded) {
        genreOptions.innerHTML = '<div class="genre-opt-empty">Loading genres...</div>';
        return;
      }
      const q = genreQuickFilter.value.trim().toLowerCase();
      const filtered = q
        ? availableGenres.filter(g => g.genre.toLowerCase().includes(q))
        : availableGenres;
      const parts = [];
      if (!q || 'all genres'.includes(q)) {
        const allSelected = !selectedGenre;
        parts.push(
          `<button type="button" class="genre-opt ${allSelected ? 'selected' : ''}" role="option" aria-selected="${allSelected}" data-genre="">` +
          `<span class="genre-opt-name">All genres</span>` +
          `</button>`
        );
      }
      for (const g of filtered) {
        const isSel = selectedGenre.toLowerCase() === g.genre.toLowerCase();
        parts.push(
          `<button type="button" class="genre-opt ${isSel ? 'selected' : ''}" role="option" aria-selected="${isSel}" data-genre="${esc(g.genre)}">` +
          `<span class="genre-opt-name">${esc(g.genre)}</span>` +
          `<span class="genre-opt-count">${g.count}</span>` +
          `</button>`
        );
      }
      if (parts.length === 0) {
        genreOptions.innerHTML = '<div class="genre-opt-empty">No genres found</div>';
      } else {
        genreOptions.innerHTML = parts.join('');
      }
    }

    async function loadGenres(force = false) {
      if (genresLoading || (genresLoaded && !force)) return;
      genresLoading = true;
      renderGenreOptions();
      try {
        const res = await fetch('/api/library/genres');
        if (!res.ok) throw new Error('HTTP ' + res.status);
        const data = await res.json();
        availableGenres = Array.isArray(data.genres) ? data.genres : [];
        genresLoaded = true;
      } catch (_) {
        if (!genresLoaded) availableGenres = [];
      } finally {
        genresLoading = false;
        renderGenreOptions();
      }
    }

    function selectGenre(genre) {
      selectedGenre = genre || '';
      closeGenrePopover();
      updateGenreUi();
      runSearch(false);
    }

    genreFilterBtn.addEventListener('click', (ev) => {
      ev.stopPropagation();
      if (genrePopover.classList.contains('hidden')) {
        openGenrePopover();
      } else {
        closeGenrePopover();
      }
    });
    genrePopover.addEventListener('click', (ev) => ev.stopPropagation());
    genreOptions.addEventListener('click', (ev) => {
      const btn = ev.target.closest('.genre-opt');
      if (!btn) return;
      selectGenre(btn.dataset.genre || '');
    });
    genreQuickFilter.addEventListener('input', renderGenreOptions);
    genreClearBtn.addEventListener('click', () => selectGenre(''));
    document.addEventListener('click', () => {
      if (!genrePopover.classList.contains('hidden')) closeGenrePopover();
    });
    document.addEventListener('keydown', (ev) => {
      if (ev.key === 'Escape' && !genrePopover.classList.contains('hidden')) {
        closeGenrePopover();
      }
    });

    function renderSearchList() {
      const list = document.getElementById('searchList');
      if (searchTracks.length === 0) {
        list.innerHTML = '<div style="font-size:13px;color:var(--muted);">' +
          (selectedGenre
            ? ('No matching tracks found in "' + esc(selectedGenre) + '".')
            : 'No matching tracks found.') +
          '</div>';
        return;
      }
      const rowsHtml = searchTracks.map(t => `
        <div class="row">
          <div class="row-info">
            <div class="row-title">${esc(t.title)}</div>
            <div class="row-sub">${esc(t.artist)}${t.album ? ' • ' + esc(t.album) : ''}</div>
          </div>
          <button class="btn primary" onclick="enqueue('${t.id}')">Queue</button>
        </div>
      `).join('');
      const moreHtml = searchHasMore
        ? `<button class="btn show-more-btn" id="showMoreBtn" ${searchLoading ? 'disabled' : ''} onclick="loadMoreSearch()">${searchLoading ? 'Loading...' : `Show More (${searchTracks.length} of ${searchTotal})`}</button>`
        : '';
      list.innerHTML = rowsHtml + moreHtml;
    }

    async function runSearch(append = false) {
      if (append && (searchLoading || !searchHasMore)) return;
      const q = document.getElementById('searchBox').value;
      if (!append) {
        searchQuery = q;
        searchTracks = [];
        searchHasMore = false;
        searchTotal = 0;
      }
      const offset = append ? searchTracks.length : 0;
      searchLoading = true;
      if (append) renderSearchList();
      try {
        const res = await fetch(
          '/api/library/search?q=' + encodeURIComponent(searchQuery) +
          (selectedGenre ? '&genre=' + encodeURIComponent(selectedGenre) : '') +
          '&limit=' + SEARCH_PAGE_SIZE +
          '&offset=' + offset
        );
        const data = await res.json();
        const incoming = data.tracks || [];
        if (append) {
          searchTracks = searchTracks.concat(incoming);
        } else {
          searchTracks = incoming;
        }
        searchHasMore = !!data.hasMore;
        searchTotal = typeof data.total === 'number' ? data.total : searchTracks.length;
      } finally {
        searchLoading = false;
        renderSearchList();
      }
    }

    window.loadMoreSearch = () => runSearch(true);

    window.enqueue = async (trackId) => {
      const res = await fetch('/api/queue', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ trackId, guestId, guestName })
      });
      const data = await res.json();
      showToast(data.message || (data.accepted ? 'Added to queue!' : (data.error || 'Could not queue')));
      refreshState();
    };

    window.vote = async (entryId) => {
      const res = await fetch('/api/queue/' + encodeURIComponent(entryId) + '/vote', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ guestId })
      });
      const data = await res.json();
      if (!data.ok && data.error) {
        showToast(data.error);
      }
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

    const AUTO_RELOAD_MS = 60000;
    let activeWs = null;
    let wsReconnectTimer = null;
    let autoReloadTimer = null;

    function connectWs() {
      if (activeWs && (activeWs.readyState === WebSocket.OPEN || activeWs.readyState === WebSocket.CONNECTING)) {
        return;
      }
      clearTimeout(wsReconnectTimer);
      const proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
      const ws = new WebSocket(proto + location.host + '/ws/guest');
      activeWs = ws;
      ws.onmessage = () => refreshState().catch(() => {});
      ws.onclose = () => {
        if (activeWs === ws) activeWs = null;
        clearTimeout(wsReconnectTimer);
        wsReconnectTimer = setTimeout(connectWs, 2500);
      };
    }

    function startAutoReload() {
      clearInterval(autoReloadTimer);
      autoReloadTimer = setInterval(() => reloadAll(false), AUTO_RELOAD_MS);
    }

    async function reloadAll(manual = false) {
      const btn = document.getElementById('reloadBtn');
      if (manual) {
        btn.classList.add('spinning');
        btn.disabled = true;
        startAutoReload();
      }
      try {
        if (!activeWs || (activeWs.readyState !== WebSocket.OPEN && activeWs.readyState !== WebSocket.CONNECTING)) {
          connectWs();
        }
        await refreshState(manual);
        if (manual) {
          loadGenres(true).catch(() => {});
        }
        const libraryVisible = !document.getElementById('view-library').classList.contains('hidden');
        if (libraryVisible && !searchLoading && (manual || searchTracks.length <= SEARCH_PAGE_SIZE)) {
          await runSearch(false);
        }
        if (manual) {
          showToast('Updated');
        }
      } catch (_) {
        if (manual) {
          showToast('Could not reach jukebox — retrying...');
        }
      } finally {
        if (manual) {
          setTimeout(() => {
            btn.classList.remove('spinning');
            btn.disabled = false;
          }, 300);
        }
      }
    }

    document.getElementById('reloadBtn').onclick = () => reloadAll(true);
    document.addEventListener('visibilitychange', () => {
      if (!document.hidden) reloadAll(false);
    });

    refreshState().catch(() => {});
    connectWs();
    startAutoReload();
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
    :root {
      --bg: #111214;
      --surface: #181A1D;
      --raised: #212428;
      --border: #2B2F36;
      --text: #F2F3F5;
      --muted: #9EA4AE;
      --accent: #F05A28;
    }
    * { box-sizing: border-box; }
    html, body {
      margin: 0; padding: 0;
      width: 100vw; height: 100vh; height: 100dvh;
      background: var(--bg); color: var(--text); overflow: hidden;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    canvas {
      position: fixed; inset: 0; width: 100vw; height: 100vh; height: 100dvh;
      opacity: 0.72; pointer-events: none;
    }
    .hud {
      position: relative; z-index: 2;
      width: 100%; height: 100%;
      display: flex; flex-direction: column; justify-content: space-between;
      padding: clamp(16px, 2.6vh, 32px) clamp(18px, 3vw, 44px);
      gap: clamp(12px, 2vh, 22px);
    }
    .top {
      display: flex; justify-content: space-between; align-items: flex-start; gap: 16px;
      flex-shrink: 0;
    }
    .np { display: flex; align-items: center; gap: clamp(12px, 1.8vw, 20px); min-width: 0; flex: 1; }
    .art {
      width: clamp(60px, 8vh, 96px); height: clamp(60px, 8vh, 96px);
      border-radius: 12px; border: 1px solid var(--border);
      object-fit: cover; background: var(--surface); flex-shrink: 0;
    }
    .title {
      font-size: clamp(22px, 3.2vw, 38px); font-weight: 700; letter-spacing: -0.025em;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .meta-row { display: flex; align-items: center; gap: 10px; margin-top: 4px; min-width: 0; }
    .artist {
      font-size: clamp(13px, 1.5vw, 19px); color: var(--muted);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .pill {
      padding: 4px 10px; border-radius: 6px;
      background: rgba(24,26,29,0.85); border: 1px solid var(--border);
      font-size: 12px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-weight: 700; color: var(--muted); white-space: nowrap; flex-shrink: 0;
    }
    .pill.accent {
      background: rgba(240,90,40,0.18); border-color: var(--accent); color: var(--accent);
    }
    .fs-btn {
      width: 38px; height: 38px; padding: 0;
      display: flex; align-items: center; justify-content: center;
      background: rgba(24,26,29,0.85); border: 1px solid var(--border);
      color: var(--text); border-radius: 8px;
      cursor: pointer; flex-shrink: 0;
    }
    .fs-btn:hover { border-color: var(--accent); color: var(--accent); }
    .stage-qr-card {
      display: flex; align-items: center; gap: 12px;
      padding: 10px 14px 10px 10px;
      border-radius: 12px;
      background: rgba(24,26,29,0.90);
      border: 1px solid var(--border);
      backdrop-filter: blur(8px);
      flex-shrink: 0;
    }
    .stage-qr-img {
      width: clamp(92px, 13vh, 148px);
      height: clamp(92px, 13vh, 148px);
      background: #FFFFFF;
      border-radius: 10px;
      padding: 6px;
      display: block;
    }
    .stage-qr-label {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 11px; font-weight: 700; letter-spacing: 0.08em;
      text-transform: uppercase; color: var(--accent);
    }
    .stage-qr-url {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: clamp(12px, 1.15vw, 15px); font-weight: 600;
      color: var(--text); margin-top: 4px; white-space: nowrap;
    }
    .lyrics {
      flex: 1; min-height: 0;
      display: flex; flex-direction: column; justify-content: center; align-items: center;
      text-align: center; width: 100%; max-width: 1200px; margin: 0 auto;
      gap: clamp(6px, 1.25vh, 14px);
      overflow: hidden;
    }
    .l-prev {
      font-size: clamp(16px, 2.0vw, 26px); color: #7C8490; opacity: 0.72;
      line-height: 1.25;
    }
    .l-active {
      font-size: clamp(26px, 3.8vw, 52px); font-weight: 700; color: var(--text);
      line-height: 1.18; letter-spacing: -0.02em;
    }
    .l-next {
      font-size: clamp(16px, 2.05vw, 27px); color: #9AA2AE;
      line-height: 1.25;
    }
    .l-next-2 {
      font-size: clamp(15px, 1.8vw, 24px); color: #7C8490; opacity: 0.78;
      line-height: 1.25;
    }
    .l-next-3 {
      font-size: clamp(14px, 1.6vw, 21px); color: #676F7B; opacity: 0.56;
      line-height: 1.25;
    }
    .bottom-dock {
      flex-shrink: 0; width: 100%;
      display: flex; flex-direction: column; gap: clamp(10px, 1.5vh, 16px);
    }
    .progress-wrap {
      display: flex; flex-direction: column; gap: 6px; width: 100%;
    }
    .progress-track {
      width: 100%; height: 8px; border-radius: 999px;
      background: rgba(33,36,40,0.9); border: 1px solid var(--border);
      overflow: hidden;
    }
    .progress-fill {
      height: 100%; width: 0%;
      background: var(--accent);
      transition: width 0.08s linear;
    }
    .progress-meta {
      display: flex; justify-content: space-between; align-items: center;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: clamp(11px, 1.1vw, 14px); color: var(--muted);
    }
    .upnext-wrap { width: 100%; }
    .upnext-label {
      font-size: 13px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-weight: 700; letter-spacing: 0.08em; color: var(--muted);
      margin-bottom: 10px; text-transform: uppercase;
    }
    .upnext-grid {
      display: grid;
      grid-template-columns: repeat(3, minmax(0, 1fr));
      gap: clamp(10px, 1.4vw, 18px);
      width: 100%;
    }
    .next-card {
      background: rgba(24,26,29,0.82);
      border: 1px solid var(--border);
      border-radius: 12px;
      padding: 14px 16px;
      display: flex; align-items: center; gap: 13px; min-width: 0;
      backdrop-filter: blur(8px);
    }
    .next-card.empty { opacity: 0.45; }
    .next-num {
      width: 32px; height: 32px; border-radius: 7px;
      background: var(--raised); border: 1px solid var(--border);
      display: flex; align-items: center; justify-content: center;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 14px; font-weight: 700; color: var(--accent); flex-shrink: 0;
    }
    .next-art {
      width: 54px; height: 54px; border-radius: 8px; object-fit: cover;
      border: 1px solid var(--border); background: var(--raised); flex-shrink: 0;
    }
    .next-info { min-width: 0; flex: 1; }
    .next-title {
      font-size: clamp(15px, 1.4vw, 19px); font-weight: 700; color: var(--text);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .next-sub {
      font-size: clamp(12.5px, 1.15vw, 15px); color: var(--muted); margin-top: 3px;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    @media (max-width: 720px) {
      .upnext-grid { grid-template-columns: 1fr; }
    }
  </style>
</head>
<body>
  <canvas id="c"></canvas>
  <div class="hud">
    <div class="top">
      <div class="np">
        <img id="art" class="art" alt="" style="visibility:hidden;" />
        <div style="min-width:0;flex:1;">
          <div class="title" id="title">Guido's Jukebox</div>
          <div class="meta-row">
            <div class="artist" id="artist">Stage Display Ready</div>
            <span class="pill" id="reqBadge" style="display:none;"></span>
          </div>
        </div>
      </div>
      <span class="pill accent" id="mixBadge" style="display:none;">MIXING</span>
      <div class="stage-qr-card" id="stageQrCard" style="display:none;">
        <img class="stage-qr-img" id="stageQrImg" src="/api/qr.svg" alt="QR Code" />
        <div>
          <div class="stage-qr-label">Scan to Add Songs</div>
          <div class="stage-qr-url" id="stageQrUrl"></div>
        </div>
      </div>
      <button class="fs-btn" id="fsBtn" title="Enter Fullscreen" aria-label="Enter Fullscreen">
        <svg id="fsIcon" width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">
          <path d="M8 3H5a2 2 0 0 0-2 2v3m18 0V5a2 2 0 0 0-2-2h-3m0 18h3a2 2 0 0 0 2-2v-3M3 16v3a2 2 0 0 0 2 2h3"/>
        </svg>
      </button>
    </div>

    <div class="lyrics">
      <div class="l-prev" id="lPrev"></div>
      <div class="l-active" id="lActive">Waiting for music...</div>
      <div class="l-next" id="lNext1"></div>
      <div class="l-next-2" id="lNext2"></div>
      <div class="l-next-3" id="lNext3"></div>
    </div>

    <div class="bottom-dock">
      <div class="progress-wrap">
        <div class="progress-track">
          <div class="progress-fill" id="progressFill"></div>
        </div>
        <div class="progress-meta">
          <span id="elapsedClock">00:00</span>
          <span id="stageStatus">Guido's Jukebox &bull; Stage View</span>
          <span id="totalClock">00:00</span>
        </div>
      </div>

      <div class="upnext-wrap">
        <div class="upnext-label">Up Next</div>
        <div class="upnext-grid" id="upNextGrid"></div>
      </div>
    </div>
  </div>

  <script>
    const canvas = document.getElementById('c');
    const ctx = canvas.getContext('2d');
    const fsBtn = document.getElementById('fsBtn');
    let bands = new Array(24).fill(0);
    let lyrics = [];
    let plainLines = [];
    let currentTrack = null;
    let currentPosMs = 0;
    let lyricsOffsetMs = 0;
    let currentDurMs = 0;
    let lastArtUrl = '';

    function syncStageArt(trackId, hasArtwork, artworkKey) {
      const art = document.getElementById('art');
      if (trackId && hasArtwork) {
        const nextUrl = '/api/artwork/' + encodeURIComponent(trackId) + '?v=' + encodeURIComponent(artworkKey || '');
        if (nextUrl !== lastArtUrl) {
          lastArtUrl = nextUrl;
          art.src = nextUrl;
        }
        art.style.visibility = 'visible';
      } else {
        if (lastArtUrl !== '') {
          lastArtUrl = '';
          art.removeAttribute('src');
        }
        art.style.visibility = 'hidden';
      }
    }

    function fmtTime(ms) {
      const s = Math.max(0, Math.floor((ms || 0) / 1000));
      return String(Math.floor(s / 60)).padStart(2, '0') + ':' + String(s % 60).padStart(2, '0');
    }

    function esc(s) {
      return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    }

    function updateProgress() {
      const pct = currentDurMs > 0 ? Math.min(100, Math.max(0, (currentPosMs / currentDurMs) * 100)) : 0;
      document.getElementById('progressFill').style.width = pct.toFixed(2) + '%';
      document.getElementById('elapsedClock').textContent = fmtTime(currentPosMs);
      document.getElementById('totalClock').textContent = fmtTime(currentDurMs);
    }

    function renderUpNext(items) {
      const grid = document.getElementById('upNextGrid');
      const cards = [];
      for (let i = 0; i < 3; i++) {
        const item = items && items[i];
        if (!item) {
          cards.push(`
            <div class="next-card empty">
              <div class="next-num">${i + 1}</div>
              <div class="next-info">
                <div class="next-title">&mdash;</div>
                <div class="next-sub">Open slot in queue</div>
              </div>
            </div>
          `);
        } else {
          const artHtml = item.hasArtwork
            ? `<img class="next-art" src="/api/artwork/${encodeURIComponent(item.id)}?v=${encodeURIComponent(item.artworkKey || '')}" alt="" />`
            : '';
          cards.push(`
            <div class="next-card">
              <div class="next-num">${i + 1}</div>
              ${artHtml}
              <div class="next-info">
                <div class="next-title">${esc(item.title)}</div>
                <div class="next-sub">${esc(item.artist)} &bull; ${esc(item.guestName || 'Auto-DJ')}</div>
              </div>
            </div>
          `);
        }
      }
      grid.innerHTML = cards.join('');
    }

    fsBtn.onclick = () => {
      if (!document.fullscreenElement) {
        document.documentElement.requestFullscreen?.();
      } else {
        document.exitFullscreen?.();
      }
    };
    const fsEnterPath = '<path d="M8 3H5a2 2 0 0 0-2 2v3m18 0V5a2 2 0 0 0-2-2h-3m0 18h3a2 2 0 0 0 2-2v-3M3 16v3a2 2 0 0 0 2 2h3"/>';
    const fsExitPath = '<path d="M8 3v3a2 2 0 0 1-2 2H3m18 0h-3a2 2 0 0 1-2-2V3m0 18v-3a2 2 0 0 1 2-2h3M3 16h3a2 2 0 0 1 2 2v3"/>';
    document.addEventListener('fullscreenchange', () => {
      const isFs = !!document.fullscreenElement;
      document.getElementById('fsIcon').innerHTML = isFs ? fsExitPath : fsEnterPath;
      fsBtn.title = isFs ? 'Exit Fullscreen' : 'Enter Fullscreen';
      fsBtn.setAttribute('aria-label', fsBtn.title);
    });

    function resize() {
      canvas.width = window.innerWidth;
      canvas.height = window.innerHeight;
    }
    window.onresize = resize;
    resize();

    function draw() {
      ctx.clearRect(0, 0, canvas.width, canvas.height);
      const w = canvas.width, h = canvas.height;
      const count = 24;
      const gap = Math.max(4, Math.floor(w * 0.004));
      const bw = (w - gap * (count + 1)) / count;
      for (let i = 0; i < count; i++) {
        const amp = (bands[i] || 0) / 255;
        const bh = Math.max(6, amp * h * 0.52);
        const x = gap + i * (bw + gap);
        ctx.fillStyle = i % 6 === 0 ? 'rgba(224,164,75,0.26)' : 'rgba(240,90,40,0.30)';
        ctx.fillRect(x, h - bh, bw, bh);
      }
      requestAnimationFrame(draw);
    }
    draw();

    function updateLyricsView() {
      const lPrev = document.getElementById('lPrev');
      const lActive = document.getElementById('lActive');
      const lNext1 = document.getElementById('lNext1');
      const lNext2 = document.getElementById('lNext2');
      const lNext3 = document.getElementById('lNext3');
      if (lyrics.length > 0) {
        const effectivePos = Math.max(0, currentPosMs + lyricsOffsetMs);
        let idx = -1;
        for (let i = 0; i < lyrics.length; i++) {
          if (lyrics[i].timeMs <= effectivePos) idx = i; else break;
        }
        if (idx < 0) {
          lPrev.textContent = '';
          lActive.textContent = lyrics[0]?.text || '';
          lNext1.textContent = lyrics[1]?.text || '';
          lNext2.textContent = lyrics[2]?.text || '';
          lNext3.textContent = lyrics[3]?.text || '';
        } else {
          lPrev.textContent = idx > 0 ? lyrics[idx - 1].text : '';
          lActive.textContent = lyrics[idx].text;
          lNext1.textContent = lyrics[idx + 1]?.text || '';
          lNext2.textContent = lyrics[idx + 2]?.text || '';
          lNext3.textContent = lyrics[idx + 3]?.text || '';
        }
      } else if (plainLines.length > 0) {
        const idx = currentDurMs > 0
          ? Math.min(plainLines.length - 1, Math.max(0, Math.floor((currentPosMs / currentDurMs) * plainLines.length)))
          : 0;
        lPrev.textContent = idx > 0 ? plainLines[idx - 1] : '';
        lActive.textContent = plainLines[idx] || '';
        lNext1.textContent = plainLines[idx + 1] || '';
        lNext2.textContent = plainLines[idx + 2] || '';
        lNext3.textContent = plainLines[idx + 3] || '';
      } else {
        lPrev.textContent = '';
        lActive.textContent = currentTrack ? currentTrack.title : 'Waiting for music...';
        lNext1.textContent = currentTrack ? currentTrack.artist : '';
        lNext2.textContent = '';
        lNext3.textContent = '';
      }
    }

    function connect() {
      const proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
      const ws = new WebSocket(proto + location.host + '/ws/stage');
      ws.onmessage = (ev) => {
        const msg = JSON.parse(ev.data);
        if (msg.type === 'fft') {
          bands = msg.bands || bands;
          currentPosMs = msg.positionMs ?? currentPosMs;
          if (typeof msg.lyricsOffsetMs === 'number') {
            lyricsOffsetMs = msg.lyricsOffsetMs;
          }
          if (typeof msg.durationMs === 'number' && msg.durationMs > 0) {
            currentDurMs = msg.durationMs;
          }
          const mixBadge = document.getElementById('mixBadge');
          if (msg.isBlending) {
            const pct = Math.round((msg.blendProgress || 0) * 100);
            mixBadge.textContent = 'MIXING ' + pct + '%';
            mixBadge.style.display = 'inline-block';
          } else {
            mixBadge.style.display = 'none';
          }
          if (msg.currentTrackId !== undefined) {
            syncStageArt(msg.currentTrackId, msg.currentHasArtwork, msg.currentArtworkKey);
          }
          updateProgress();
          updateLyricsView();
        } else if (msg.type === 'state') {
          const np = msg.currentTrack;
          currentTrack = np || null;
          document.getElementById('title').textContent = np ? np.title : "Guido's Jukebox";
          document.getElementById('artist').textContent = np ? np.artist : 'Waiting for tracks';
          const reqBadge = document.getElementById('reqBadge');
          if (msg.requestedBy) {
            reqBadge.textContent = 'By ' + msg.requestedBy;
            reqBadge.style.display = 'inline-block';
          } else {
            reqBadge.style.display = 'none';
          }
          const qrCard = document.getElementById('stageQrCard');
          if (msg.showQrInStageView && msg.guestUrl) {
            document.getElementById('stageQrUrl').textContent = msg.guestUrl;
            qrCard.style.display = 'flex';
          } else {
            qrCard.style.display = 'none';
          }
          syncStageArt(np ? np.id : null, !!(np && np.hasArtwork), np ? np.artworkKey : '');
          currentPosMs = msg.positionMs || 0;
          lyricsOffsetMs = msg.lyricsOffsetMs || 0;
          currentDurMs = msg.durationMs || (np ? np.durationMs || 0 : 0);
          updateProgress();
          renderUpNext(msg.upNext || []);
          lyrics = msg.lyrics || [];
          plainLines = (msg.plainLyrics || '')
            .split(/\r?\n/)
            .map(s => s.trim())
            .filter(Boolean);
          updateLyricsView();
        }
      };
      ws.onclose = () => setTimeout(connect, 2500);
    }
    renderUpNext([]);
    connect();
  </script>
</body>
</html>''';
}
