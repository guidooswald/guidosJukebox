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
    .np-dedication {
      font-size: 11.5px; color: var(--accent); margin-top: 2px; font-style: italic;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .reaction-bar {
      display: flex; align-items: center; gap: 6px;
      margin-top: 8px; padding-top: 8px;
      border-top: 1px solid var(--border);
    }
    .reaction-label {
      font-size: 10.5px; color: var(--muted); font-weight: 600;
      text-transform: uppercase; letter-spacing: 0.04em; margin-right: 2px;
    }
    .react-btn {
      flex: 1; min-width: 0;
      background: var(--raised); border: 1px solid var(--border);
      border-radius: 8px; padding: 5px 4px; font-size: 16px; line-height: 1.1;
      cursor: pointer; transition: transform 120ms ease, border-color 120ms ease;
    }
    .react-btn:hover, .react-btn:active { border-color: var(--accent); transform: scale(1.08); }
    .disc-bar {
      display: flex; align-items: center; gap: 6px;
      overflow-x: auto; padding: 8px 0 2px;
      scrollbar-width: none;
    }
    .disc-bar::-webkit-scrollbar { display: none; }
    .disc-chip {
      flex-shrink: 0;
      background: var(--raised); border: 1px solid var(--border); color: var(--muted);
      border-radius: 999px; padding: 5px 10px; font-size: 11.5px; font-weight: 600;
      cursor: pointer; white-space: nowrap;
    }
    .disc-chip:hover { color: var(--text); border-color: var(--accent); }
    .disc-chip.active { background: var(--accent); border-color: var(--accent); color: #fff; }
    .row-dedication {
      font-size: 11.5px; color: var(--accent); font-style: italic; margin-top: 2px;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .wait-badge {
      display: inline-block; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 10.5px; font-weight: 600; color: var(--text);
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 5px; padding: 1px 6px; margin-left: 4px;
    }
    .section-head {
      font-size: 11px; font-weight: 700; letter-spacing: 0.08em;
      text-transform: uppercase; color: var(--muted);
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      margin-bottom: 10px;
    }
    .group-row {
      width: 100%; text-align: left; cursor: pointer;
      background: var(--raised); border: 1px solid var(--border); color: var(--text);
      border-radius: 9px; padding: 10px 12px;
      display: flex; justify-content: space-between; align-items: center; gap: 10px;
    }
    .group-row:hover { border-color: var(--accent); }
    .dedication-input {
      width: 100%; background: var(--raised); border: 1px solid var(--border);
      color: var(--text); padding: 8px 11px; border-radius: 8px; font-size: 12.5px;
      margin-top: 8px;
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
      <section class="card" id="npCard">
        <div class="np-wrap">
          <img id="npArt" class="cover" alt="" />
          <div style="min-width:0;flex:1;">
            <div style="font-size:10.5px;color:var(--accent);font-weight:700;text-transform:uppercase;letter-spacing:0.04em;">Now Playing</div>
            <div class="np-title" id="npTitle">Nothing playing yet</div>
            <div class="np-sub" id="npSub">Pick a song below to start the party</div>
            <div class="np-dedication hidden" id="npDedication"></div>
          </div>
          <button class="btn hidden" id="skipVoteBtn" type="button" title="Vote to skip the current song" style="white-space:nowrap;">Skip</button>
        </div>
        <div class="reaction-bar hidden" id="reactionBar" aria-label="Send live reaction to TV stage">
          <span class="reaction-label">React</span>
          <button type="button" class="react-btn" data-emoji="&#128293;" aria-label="Fire reaction">&#128293;</button>
          <button type="button" class="react-btn" data-emoji="&#10084;&#65039;" aria-label="Heart reaction">&#10084;&#65039;</button>
          <button type="button" class="react-btn" data-emoji="&#128588;" aria-label="Hands up reaction">&#128588;</button>
          <button type="button" class="react-btn" data-emoji="&#128131;" aria-label="Dance reaction">&#128131;</button>
          <button type="button" class="react-btn" data-emoji="&#127881;" aria-label="Party reaction">&#127881;</button>
          <button type="button" class="react-btn" data-emoji="&#128079;" aria-label="Clap reaction">&#128079;</button>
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

      <section id="historyCard" class="card hidden" style="margin-top:12px;">
        <div class="section-head">Recently Played</div>
        <div class="list" id="historyList"></div>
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
          <div class="disc-bar" id="discoveryBar" role="tablist" aria-label="Discovery shortcuts">
            <button type="button" class="disc-chip active" data-disc="all">All</button>
            <button type="button" class="disc-chip" data-disc="surprise">Surprise Me</button>
            <button type="button" class="disc-chip" data-disc="recent">Recently Added</button>
            <button type="button" class="disc-chip" data-disc="artist">Artists</button>
            <button type="button" class="disc-chip" data-disc="album">Albums</button>
            <button type="button" class="disc-chip" data-disc="folder">Folders</button>
          </div>
          <div id="genreActiveBar" class="genre-active-bar hidden" style="flex-wrap:wrap;gap:6px;">
            <span class="genre-chip hidden" id="genreChipWrap">
              <span id="genreActiveLabel"></span>
              <button id="genreClearBtn" class="genre-clear-btn" type="button" title="Clear genre filter" aria-label="Clear genre filter">&times;</button>
            </span>
            <span class="genre-chip hidden" id="browseChipWrap">
              <span id="browseActiveLabel"></span>
              <button id="browseClearBtn" class="genre-clear-btn" type="button" title="Clear browse filter" aria-label="Clear browse filter">&times;</button>
            </span>
          </div>
          <input id="dedicationInput" class="dedication-input" type="text" maxlength="100" placeholder="Optional dedication note (shown on TV stage)..." />
        </div>
        <div class="list" id="searchList"></div>
      </section>

      <section id="view-upload" class="card hidden">
        <div class="section-head">Upload a Song</div>
        <p style="margin-top:0;font-size:13px;color:var(--muted);">
          Upload an audio file (MP3, FLAC, M4A, OGG, WAV &mdash; max 50 MB) straight into the jukebox queue.
        </p>
        <input id="fileInput" type="file" accept=".mp3,.flac,.m4a,.aac,.ogg,.opus,.wav,audio/*" style="width:100%;margin-bottom:12px;" />
        <button class="btn primary" id="uploadBtn" style="width:100%;padding:10px;">Upload &amp; Queue</button>
        <div id="uploadStatus" style="margin-top:10px;font-size:12px;color:var(--muted);"></div>

        <hr style="border:none;border-top:1px solid var(--border);margin:18px 0;" />
        <div class="section-head">Share a Party Photo to TV</div>
        <p style="margin-top:0;font-size:13px;color:var(--muted);">
          Post a photo (JPG, PNG, or WebP &mdash; max 10 MB) to appear softly on the Stage View Photo Wall.
        </p>
        <input id="photoInput" type="file" accept=".jpg,.jpeg,.png,.webp,image/jpeg,image/png,image/webp" style="width:100%;margin-bottom:8px;" />
        <input id="photoCaptionInput" class="search-input" type="text" maxlength="80" placeholder="Optional caption (e.g. Happy Birthday!)" style="margin-bottom:10px;" />
        <button class="btn primary" id="photoUploadBtn" style="width:100%;padding:10px;">Share Photo to TV</button>
        <div id="photoStatus" style="margin-top:10px;font-size:12px;color:var(--muted);"></div>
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
        document.getElementById('historyCard').classList.toggle('hidden', btn.dataset.view !== 'queue' || lastHistoryCount === 0);
        document.getElementById('viewsScroll').scrollTop = 0;
        if (btn.dataset.view === 'queue') {
          refreshHistory().catch(() => {});
        } else if (btn.dataset.view === 'library') {
          runSearch();
          if (!genresLoaded) loadGenres(false);
        }
      };
    });

    function fmtWait(ms) {
      if (typeof ms !== 'number' || ms < 45000) return 'Up next';
      return '~' + Math.max(1, Math.round(ms / 60000)) + ' min';
    }

    function fmtTimeAgo(tsMs) {
      const diffSec = Math.max(0, Math.floor((Date.now() - (tsMs || 0)) / 1000));
      if (diffSec < 60) return 'just now';
      const min = Math.floor(diffSec / 60);
      if (min < 60) return min + 'm ago';
      const hr = Math.floor(min / 60);
      return hr + 'h ago';
    }

    let lastHistoryCount = 0;
    async function refreshHistory() {
      const res = await fetch('/api/history');
      if (!res.ok) return;
      const data = await res.json();
      const entries = (data.entries || []).slice(0, 12);
      lastHistoryCount = entries.length;
      const card = document.getElementById('historyCard');
      const queueActive = !document.getElementById('view-queue').classList.contains('hidden');
      card.classList.toggle('hidden', !queueActive || entries.length === 0);
      if (entries.length === 0) return;
      document.getElementById('historyList').innerHTML = entries.map(e => `
        <div class="row">
          <div class="row-info">
            <div class="row-title">${esc(e.title)}</div>
            <div class="row-sub">${esc(e.artist)} • ${esc(e.guestName || 'Auto-DJ')} • ${fmtTimeAgo(e.startedAtMs)}</div>
          </div>
          ${e.wasSkipped ? '<span class="wait-badge">Skipped</span>' : ''}
        </div>
      `).join('');
    }

    window.sendReaction = async (emoji) => {
      try {
        const res = await fetch('/api/reactions', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ emoji, guestId, guestName })
        });
        const data = await res.json();
        if (!res.ok) {
          showToast(data.error || 'Could not send reaction');
        } else {
          showToast('Sent ' + emoji + ' to TV Stage!');
        }
      } catch (_) {
        showToast('Could not send reaction');
      }
    };

    let lastQueueSig = '';
    function renderQueueAnimated(qList, queue) {
      const sig = queue.map(e => `${e.id}:${e.voteScore}:${e.hasVoted ? 1 : 0}:${e.isOwn ? 1 : 0}:${e.canRemove ? 1 : 0}:${e.isLockedNext ? 1 : 0}:${e.guestName}:${e.dedication || ''}:${Math.round((e.estimatedWaitMs || 0) / 60000)}`).join('|');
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
            <div class="row-sub">${esc(e.track.artist)} • ${esc(e.guestName)} (R${e.roundIndex})<span class="wait-badge">${esc(fmtWait(e.estimatedWaitMs))}</span></div>
            ${e.dedication ? `<div class="row-dedication">&ldquo;${esc(e.dedication)}&rdquo;</div>` : ''}
          </div>
          ${e.isLockedNext
            ? '<span class="lock-badge" title="Locked as next song — upvotes move songs up to #2 max">&#128274; Next</span>'
            : `<div style="display:flex;align-items:center;gap:6px;flex-shrink:0;">
                <button class="btn ${e.hasVoted ? 'voted' : ''}" ${e.isOwn ? 'disabled title="Your song (cannot self-upvote)"' : `data-qact="vote" data-id="${esc(e.id)}"`}>&#9650; ${e.voteScore}</button>
                ${e.canRemove ? `<button class="btn" title="Remove your song from queue" aria-label="Remove song" data-qact="remove" data-id="${esc(e.id)}" style="padding:7px 9px;color:var(--muted);">&times;</button>` : ''}
              </div>`}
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

    let lastNpTrackId = '';
    let lastGuestArtUrl = '';
    let guestArtToken = 0;
    async function refreshState(forceArtworkBust = false) {
      const res = await fetch('/api/queue?guestId=' + encodeURIComponent(guestId));
      if (!res.ok) throw new Error('HTTP ' + res.status);
      const data = await res.json();
      const np = data.currentTrack;
      document.getElementById('npTitle').textContent = np ? np.title : 'Nothing playing yet';
      document.getElementById('npSub').textContent = np ? (np.artist + (data.requestedBy ? ' • ' + data.requestedBy : '')) : 'Pick a song to start';
      const dedEl = document.getElementById('npDedication');
      if (np && data.currentDedication) {
        dedEl.textContent = '\u201C' + data.currentDedication + '\u201D';
        dedEl.classList.remove('hidden');
      } else {
        dedEl.classList.add('hidden');
      }
      document.getElementById('reactionBar').classList.toggle('hidden', !(np && data.reactionsEnabled !== false));
      const art = document.getElementById('npArt');
      if (np && np.hasArtwork) {
        const key = forceArtworkBust ? (String(np.artworkKey || '') + '_' + Date.now()) : (np.artworkKey || '');
        const nextUrl = '/api/artwork/' + encodeURIComponent(np.id) + '?v=' + encodeURIComponent(key);
        if (forceArtworkBust || nextUrl !== lastGuestArtUrl) {
          lastGuestArtUrl = nextUrl;
          const token = ++guestArtToken;
          art.style.visibility = 'hidden';
          art.removeAttribute('src');
          const probe = new Image();
          probe.onload = () => {
            if (token !== guestArtToken) return;
            art.src = nextUrl;
            art.style.visibility = 'visible';
          };
          probe.onerror = () => {
            if (token !== guestArtToken) return;
            lastGuestArtUrl = '';
            art.removeAttribute('src');
            art.style.visibility = 'hidden';
          };
          probe.src = nextUrl;
        }
      } else {
        guestArtToken++;
        lastGuestArtUrl = '';
        art.removeAttribute('src');
        art.style.visibility = 'hidden';
      }

      const skipBtn = document.getElementById('skipVoteBtn');
      const skipThresh = data.voteToSkipThreshold || 0;
      if (np && skipThresh > 0) {
        skipBtn.classList.remove('hidden');
        skipBtn.classList.toggle('voted', !!data.hasVotedSkip);
        skipBtn.textContent = 'Skip (' + (data.skipVoteCount || 0) + '/' + skipThresh + ')';
      } else {
        skipBtn.classList.add('hidden');
      }
      if (typeof data.wishlistEnabled === 'boolean') {
        wishlistEnabled = data.wishlistEnabled;
      }

      renderQueueAnimated(document.getElementById('queueList'), data.queue || []);
      const npId = np ? np.id : '';
      if (npId !== lastNpTrackId) {
        lastNpTrackId = npId;
        refreshHistory().catch(() => {});
      }
    }

    let searchTracks = [];
    let browseGroups = [];
    let activeDiscoveryMode = 'all';
    let selectedArtist = '';
    let selectedAlbum = '';
    let selectedDirectory = '';
    let searchHasMore = false;
    let searchTotal = 0;
    let searchLoading = false;
    let searchQuery = '';
    let wishlistEnabled = true;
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
    const genreChipWrap = document.getElementById('genreChipWrap');
    const genreActiveLabel = document.getElementById('genreActiveLabel');
    const genreClearBtn = document.getElementById('genreClearBtn');
    const browseChipWrap = document.getElementById('browseChipWrap');
    const browseActiveLabel = document.getElementById('browseActiveLabel');
    const browseClearBtn = document.getElementById('browseClearBtn');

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
      const browseLabel = selectedArtist
        ? ('Artist: ' + selectedArtist)
        : (selectedAlbum
          ? ('Album: ' + selectedAlbum)
          : (selectedDirectory ? ('Folder: ' + selectedDirectory.split(/[\\/]/).pop()) : ''));
      const hasBrowse = !!browseLabel;
      genreFilterBtn.classList.toggle('active', hasGenre);
      genreFilterBtn.title = hasGenre
        ? ('Genre: ' + selectedGenre + ' — click to change')
        : 'Filter by genre';
      genreChipWrap.classList.toggle('hidden', !hasGenre);
      genreActiveLabel.textContent = hasGenre ? ('Genre: ' + selectedGenre) : '';
      browseChipWrap.classList.toggle('hidden', !hasBrowse);
      browseActiveLabel.textContent = browseLabel;
      genreActiveBar.classList.toggle('hidden', !(hasGenre || hasBrowse));
    }

    document.querySelectorAll('#discoveryBar .disc-chip').forEach(chip => {
      chip.onclick = () => {
        activeDiscoveryMode = chip.dataset.disc;
        selectedArtist = '';
        selectedAlbum = '';
        selectedDirectory = '';
        document.querySelectorAll('#discoveryBar .disc-chip').forEach(c => c.classList.toggle('active', c === chip));
        updateGenreUi();
        runSearch(false);
      };
    });
    browseClearBtn.addEventListener('click', () => {
      selectedArtist = '';
      selectedAlbum = '';
      selectedDirectory = '';
      updateGenreUi();
      runSearch(false);
    });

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

    function isBrowseGroupMode() {
      return (activeDiscoveryMode === 'artist' && !selectedArtist) ||
        (activeDiscoveryMode === 'album' && !selectedAlbum) ||
        (activeDiscoveryMode === 'folder' && !selectedDirectory);
    }

    document.getElementById('reactionBar').addEventListener('click', (ev) => {
      const btn = ev.target.closest('button[data-emoji]');
      if (btn) sendReaction(btn.dataset.emoji);
    });
    document.getElementById('queueList').addEventListener('click', (ev) => {
      const btn = ev.target.closest('button[data-qact]');
      if (!btn || btn.disabled) return;
      if (btn.dataset.qact === 'vote') vote(btn.dataset.id);
      else if (btn.dataset.qact === 'remove') removeOwn(btn.dataset.id);
    });
    document.getElementById('searchList').addEventListener('click', (ev) => {
      const btn = ev.target.closest('[data-sact]');
      if (!btn || btn.disabled) return;
      const act = btn.dataset.sact;
      if (act === 'group') pickBrowseGroup(Number(btn.dataset.idx));
      else if (act === 'enqueue') enqueue(btn.dataset.id);
      else if (act === 'more') loadMoreSearch();
      else if (act === 'shuffle') runSearch(false);
      else if (act === 'wish') requestWishList();
    });

    function renderBrowseGroups() {
      const list = document.getElementById('searchList');
      if (browseGroups.length === 0) {
        list.innerHTML = '<div style="font-size:13px;color:var(--muted);">No matching items found.</div>';
        return;
      }
      list.innerHTML = browseGroups.map((g, idx) => {
        const displayName = g.name;
        return `
          <button type="button" class="group-row" data-sact="group" data-idx="${idx}">
            <div class="row-info" style="flex:1;">
              <div class="row-title">${esc(displayName)}</div>
            </div>
            <span class="wait-badge">${g.count}</span>
          </button>
        `;
      }).join('');
    }

    window.pickBrowseGroup = (idx) => {
      const g = browseGroups[idx];
      if (!g) return;
      if (activeDiscoveryMode === 'artist') selectedArtist = g.name;
      else if (activeDiscoveryMode === 'album') selectedAlbum = g.name;
      else if (activeDiscoveryMode === 'folder') selectedDirectory = g.id || g.name;
      updateGenreUi();
      runSearch(false);
    };

    function renderSearchList() {
      if (isBrowseGroupMode()) {
        renderBrowseGroups();
        return;
      }
      const list = document.getElementById('searchList');
      const trimmedQ = searchQuery.trim();
      const wishHtml = (wishlistEnabled && trimmedQ.length >= 2)
        ? `<div class="row" style="margin-top:6px;border-style:dashed;">
            <div class="row-info">
              <div class="row-title">Can't find &ldquo;${esc(trimmedQ)}&rdquo;?</div>
              <div class="row-sub">Send a Wish List request to the host</div>
            </div>
            <button type="button" class="btn primary" id="wishRequestBtn" data-sact="wish">Request Song</button>
          </div>`
        : '';
      if (searchTracks.length === 0) {
        list.innerHTML = '<div style="font-size:13px;color:var(--muted);">' +
          (selectedGenre
            ? ('No matching tracks found in "' + esc(selectedGenre) + '".')
            : 'No matching tracks found.') +
          '</div>' + wishHtml;
        return;
      }
      const rowsHtml = searchTracks.map(t => `
        <div class="row">
          <div class="row-info">
            <div class="row-title">${esc(t.title)}</div>
            <div class="row-sub">${esc(t.artist)}${t.album ? ' • ' + esc(t.album) : ''}</div>
          </div>
          <button class="btn primary" data-sact="enqueue" data-id="${esc(t.id)}">Queue</button>
        </div>
      `).join('');
      const moreHtml = searchHasMore
        ? `<button class="btn show-more-btn" id="showMoreBtn" ${searchLoading ? 'disabled' : ''} data-sact="more">${searchLoading ? 'Loading...' : `Show More (${searchTracks.length} of ${searchTotal})`}</button>`
        : (activeDiscoveryMode === 'surprise'
          ? `<button class="btn show-more-btn" data-sact="shuffle">Shuffle Again</button>`
          : '');
      list.innerHTML = rowsHtml + moreHtml + wishHtml;
    }

    window.requestWishList = async () => {
      const q = searchQuery.trim();
      if (q.length < 2) return;
      const btn = document.getElementById('wishRequestBtn');
      if (btn) btn.disabled = true;
      try {
        const res = await fetch('/api/wishlist', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ query: q, guestId, guestName })
        });
        const data = await res.json();
        showToast(data.message || data.error || 'Wish List updated');
      } catch (_) {
        showToast('Could not submit request.');
      } finally {
        if (btn) btn.disabled = false;
      }
    };

    async function runSearch(append = false) {
      if (append && (searchLoading || !searchHasMore || isBrowseGroupMode())) return;
      const q = document.getElementById('searchBox').value;
      if (isBrowseGroupMode()) {
        searchQuery = q;
        searchLoading = true;
        try {
          const res = await fetch(
            '/api/library/browse?by=' + encodeURIComponent(activeDiscoveryMode) +
            '&q=' + encodeURIComponent(q) + '&limit=80'
          );
          const data = await res.json();
          browseGroups = Array.isArray(data.groups) ? data.groups : [];
        } finally {
          searchLoading = false;
          renderBrowseGroups();
        }
        return;
      }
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
        const params = new URLSearchParams();
        if (activeDiscoveryMode === 'surprise') {
          params.set('mode', 'surprise');
          params.set('limit', '15');
        } else if (activeDiscoveryMode === 'recent') {
          params.set('mode', 'recent');
          params.set('limit', String(SEARCH_PAGE_SIZE));
          params.set('offset', String(offset));
        } else {
          params.set('q', searchQuery);
          if (selectedGenre) params.set('genre', selectedGenre);
          if (selectedArtist) params.set('artist', selectedArtist);
          if (selectedAlbum) params.set('album', selectedAlbum);
          if (selectedDirectory) params.set('directory', selectedDirectory);
          params.set('limit', String(SEARCH_PAGE_SIZE));
          params.set('offset', String(offset));
        }
        const res = await fetch('/api/library/search?' + params.toString());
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
      const dedInput = document.getElementById('dedicationInput');
      const dedication = dedInput ? dedInput.value.trim().slice(0, 100) : '';
      const res = await fetch('/api/queue', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ trackId, guestId, guestName, dedication: dedication || undefined })
      });
      const data = await res.json();
      if (data.accepted && dedInput) dedInput.value = '';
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

    window.removeOwn = async (entryId) => {
      const res = await fetch(
        '/api/queue/' + encodeURIComponent(entryId) + '?guestId=' + encodeURIComponent(guestId),
        { method: 'DELETE' }
      );
      const data = await res.json();
      showToast(data.ok ? 'Removed from queue' : (data.error || 'Could not remove'));
      refreshState();
    };

    document.getElementById('skipVoteBtn').onclick = async () => {
      const res = await fetch('/api/playback/vote-skip', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ guestId })
      });
      const data = await res.json();
      if (!data.ok && data.error) {
        showToast(data.error);
      } else if (data.skipped) {
        showToast('Crowd voted to skip!');
      } else {
        showToast('Skip vote: ' + data.votes + '/' + data.threshold);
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
        status.textContent = data.pendingApproval
          ? (data.message || ('Uploaded — waiting for host approval: ' + data.title))
          : ('Uploaded & queued: ' + data.title);
        input.value = '';
        refreshState();
      } else {
        status.textContent = data.error || 'Upload failed.';
      }
    };

    document.getElementById('photoUploadBtn').onclick = async () => {
      const input = document.getElementById('photoInput');
      const captionEl = document.getElementById('photoCaptionInput');
      const status = document.getElementById('photoStatus');
      if (!input.files || !input.files[0]) {
        status.textContent = 'Select a photo (JPG, PNG, or WebP) first.';
        return;
      }
      const file = input.files[0];
      status.textContent = 'Uploading ' + file.name + '...';
      try {
        const res = await fetch('/api/photos', {
          method: 'POST',
          headers: {
            'X-File-Name': encodeURIComponent(file.name),
            'X-Guest-Id': encodeURIComponent(guestId),
            'X-Guest-Name': encodeURIComponent(guestName),
            'X-Photo-Caption': encodeURIComponent(captionEl.value.trim().slice(0, 80))
          },
          body: file
        });
        const data = await res.json();
        if (res.ok && data.ok) {
          status.textContent = data.message || 'Photo shared to the TV Stage!';
          input.value = '';
          captionEl.value = '';
        } else {
          status.textContent = data.error || 'Photo upload failed.';
        }
      } catch (_) {
        status.textContent = 'Could not upload photo.';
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
    refreshHistory().catch(() => {});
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
      opacity: 0.72; pointer-events: none; z-index: 2;
      transition: opacity 600ms ease;
    }
    body.photo-wall-active canvas { opacity: 0.42; }
    .photo-wall-layer {
      position: fixed;
      inset: clamp(18px, 3vh, 36px) clamp(22px, 3.2vw, 48px);
      z-index: 1; pointer-events: none; overflow: hidden;
      display: flex; align-items: center; justify-content: center;
      opacity: 0; transition: opacity 900ms ease;
    }
    .photo-slot {
      position: absolute; inset: 0; width: 100%; height: 100%;
      object-fit: contain; object-position: center; opacity: 0;
      transition: opacity 1600ms ease;
      filter: saturate(0.95) brightness(0.92) drop-shadow(0 18px 48px rgba(0, 0, 0, 0.65));
    }
    .photo-slot.active { opacity: 1; }
    .reactions-layer {
      position: fixed; inset: 0; z-index: 18; pointer-events: none; overflow: hidden;
    }
    .reaction-bubble {
      position: absolute; bottom: 13%;
      display: inline-flex; flex-direction: column; align-items: center; gap: 2px;
      animation: floatReaction 3.6s cubic-bezier(0.22, 1, 0.36, 1) forwards;
      will-change: transform, opacity;
      filter: drop-shadow(0 6px 14px rgba(0, 0, 0, 0.45));
    }
    .reaction-emoji { font-size: clamp(28px, 3.8vw, 48px); line-height: 1; }
    .reaction-who {
      font-size: 11px; font-weight: 700; color: #fff;
      background: rgba(17, 18, 20, 0.72); border: 1px solid rgba(255, 255, 255, 0.16);
      padding: 1px 6px; border-radius: 999px; white-space: nowrap;
    }
    @keyframes floatReaction {
      0% { transform: translateY(0) translateX(0) scale(0.7); opacity: 0; }
      12% { transform: translateY(-28px) translateX(6px) scale(1.06); opacity: 0.96; }
      65% { opacity: 0.85; }
      100% { transform: translateY(-64vh) translateX(var(--drift, 0px)) scale(0.95); opacity: 0; }
    }
    .dedication-pill {
      padding: 4px 11px; border-radius: 999px;
      background: rgba(240,90,40,0.16); border: 1px solid rgba(240,90,40,0.52);
      font-size: clamp(11.5px, 1.1vw, 14px); font-style: italic; font-weight: 600;
      color: #F6D5C8; max-width: 44vw;
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
    }
    .hud {
      position: relative; z-index: 3;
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
      text-shadow: 0 2px 10px rgba(0,0,0,0.92);
    }
    .meta-row { display: flex; align-items: center; gap: 10px; margin-top: 4px; min-width: 0; }
    .artist {
      font-size: clamp(13px, 1.5vw, 19px); color: var(--muted);
      white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
      text-shadow: 0 2px 10px rgba(0,0,0,0.92);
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
    .stage-qr-group {
      display: flex; align-items: stretch; gap: 10px; flex-shrink: 0;
    }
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
    .announcement-banner {
      position: fixed;
      top: clamp(24px, 4.5vh, 56px);
      left: 50%;
      transform: translateX(-50%) translateY(-18px);
      width: min(92vw, 1180px);
      padding: clamp(22px, 3vh, 38px) clamp(26px, 4vw, 52px);
      border-radius: 18px;
      background: rgba(17, 18, 20, 0.96);
      border: 3px solid var(--accent);
      box-shadow: 0 24px 64px rgba(0, 0, 0, 0.72);
      text-align: center;
      z-index: 25;
      opacity: 0;
      pointer-events: none;
      transition: opacity 260ms ease, transform 260ms cubic-bezier(0.22, 1, 0.36, 1);
    }
    .announcement-banner.visible {
      opacity: 1;
      transform: translateX(-50%) translateY(0);
    }
    .announcement-eyebrow {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: clamp(12px, 1.3vw, 16px);
      font-weight: 700;
      letter-spacing: 0.16em;
      text-transform: uppercase;
      color: var(--accent);
      margin-bottom: 10px;
    }
    .announcement-text {
      font-size: clamp(34px, 5vw, 68px);
      font-weight: 800;
      line-height: 1.15;
      color: var(--text);
      letter-spacing: -0.02em;
      word-break: break-word;
    }
    .lyrics {
      flex: 1; min-height: 0;
      display: flex; flex-direction: column; justify-content: center; align-items: center;
      text-align: center; width: 100%; max-width: 1200px; margin: 0 auto;
      gap: clamp(6px, 1.25vh, 14px);
      overflow: hidden;
      padding: 14px 24px;
      border-radius: 20px;
      transition: background 500ms ease;
    }
    body.photo-wall-active .lyrics {
      background: radial-gradient(ellipse at center, rgba(12,13,16,0.56) 0%, rgba(12,13,16,0.24) 56%, rgba(12,13,16,0) 80%);
    }
    .l-prev {
      font-size: clamp(16px, 2.0vw, 26px); color: #7C8490; opacity: 0.72;
      line-height: 1.25;
      text-shadow: 0 2px 6px rgba(0,0,0,0.96), 0 0 18px rgba(0,0,0,0.94), 0 0 38px rgba(0,0,0,0.86);
    }
    .l-active {
      font-size: clamp(26px, 3.8vw, 52px); font-weight: 700; color: var(--text);
      line-height: 1.18; letter-spacing: -0.02em;
      text-shadow: 0 2px 6px rgba(0,0,0,0.96), 0 0 18px rgba(0,0,0,0.94), 0 0 38px rgba(0,0,0,0.86);
    }
    .l-next {
      font-size: clamp(16px, 2.05vw, 27px); color: #9AA2AE;
      line-height: 1.25;
      text-shadow: 0 2px 6px rgba(0,0,0,0.96), 0 0 18px rgba(0,0,0,0.94), 0 0 38px rgba(0,0,0,0.86);
    }
    .l-next-2 {
      font-size: clamp(15px, 1.8vw, 24px); color: #7C8490; opacity: 0.78;
      line-height: 1.25;
      text-shadow: 0 2px 6px rgba(0,0,0,0.96), 0 0 18px rgba(0,0,0,0.94), 0 0 38px rgba(0,0,0,0.86);
    }
    .l-next-3 {
      font-size: clamp(14px, 1.6vw, 21px); color: #676F7B; opacity: 0.56;
      line-height: 1.25;
      text-shadow: 0 2px 6px rgba(0,0,0,0.96), 0 0 18px rgba(0,0,0,0.94), 0 0 38px rgba(0,0,0,0.86);
    }
    body.photo-wall-active .l-prev,
    body.photo-wall-active .l-next-2 { color: #C2C9D4; opacity: 0.90; }
    body.photo-wall-active .l-next { color: #D8DEE7; opacity: 0.96; }
    body.photo-wall-active .l-next-3 { color: #AEB6C2; opacity: 0.80; }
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
      text-shadow: 0 2px 10px rgba(0,0,0,0.92);
    }
    .upnext-wrap { width: 100%; }
    .upnext-label {
      font-size: 13px; font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-weight: 700; letter-spacing: 0.08em; color: var(--muted);
      margin-bottom: 10px; text-transform: uppercase;
      text-shadow: 0 2px 10px rgba(0,0,0,0.92);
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
  <div id="photoWallLayer" class="photo-wall-layer" aria-hidden="true">
    <img id="photoSlotA" class="photo-slot" alt="" />
    <img id="photoSlotB" class="photo-slot" alt="" />
  </div>
  <canvas id="c"></canvas>
  <div id="reactionsLayer" class="reactions-layer" aria-hidden="true"></div>
  <div id="announcementBanner" class="announcement-banner" role="status" aria-live="polite">
    <div class="announcement-eyebrow">Announcement</div>
    <div class="announcement-text" id="announcementText"></div>
  </div>
  <div class="hud">
    <div class="top">
      <div class="np">
        <img id="art" class="art" alt="" style="visibility:hidden;" />
        <div style="min-width:0;flex:1;">
          <div class="title" id="title">Guido's Jukebox</div>
          <div class="meta-row">
            <div class="artist" id="artist">Stage Display Ready</div>
            <span class="pill" id="reqBadge" style="display:none;"></span>
            <span class="dedication-pill" id="dedicationPill" style="display:none;"></span>
          </div>
        </div>
      </div>
      <span class="pill accent" id="mixBadge" style="display:none;">MIXING</span>
      <div class="stage-qr-group" id="stageQrGroup" style="display:none;">
        <div class="stage-qr-card" id="stageWifiQrCard" style="display:none;">
          <img class="stage-qr-img" id="stageWifiQrImg" src="/api/wifi-qr.svg" alt="Wi-Fi QR Code" />
          <div>
            <div class="stage-qr-label">1. Join Wi-Fi</div>
            <div class="stage-qr-url" id="stageWifiSsid"></div>
          </div>
        </div>
        <div class="stage-qr-card" id="stageQrCard" style="display:none;">
          <img class="stage-qr-img" id="stageQrImg" src="/api/qr.svg" alt="QR Code" />
          <div>
            <div class="stage-qr-label" id="stageQrLabel">Scan to Add Songs</div>
            <div class="stage-qr-url" id="stageQrUrl"></div>
          </div>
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
    let artLoadToken = 0;
    let failedArtUrl = '';
    let artRetryAfterMs = 0;
    let announcementHideTimer = null;
    let photoWallEnabled = false;
    let photoList = [];
    let photoSig = '';
    let photoIndex = 0;
    let photoSlotToggle = false;
    let photoTimer = null;
    let currentPhotoCredit = '';

    function updatePhotoWallOpacity() {
      const layer = document.getElementById('photoWallLayer');
      const hasPhotos = photoWallEnabled && photoList.length > 0;
      document.body.classList.toggle('photo-wall-active', hasPhotos);
      if (!hasPhotos) {
        layer.style.opacity = '0';
        return;
      }
      const showingLyrics = (lyrics.length > 0 || plainLines.length > 0);
      layer.style.opacity = showingLyrics ? '0.68' : '0.88';
    }

    function updateStageStatusLine() {
      const status = document.getElementById('stageStatus');
      if (photoWallEnabled && photoList.length > 0 && currentPhotoCredit) {
        status.textContent = "Photo: " + currentPhotoCredit;
      } else {
        status.textContent = "Guido's Jukebox • Stage View";
      }
    }

    function showPhotoSlide(photo) {
      const slotA = document.getElementById('photoSlotA');
      const slotB = document.getElementById('photoSlotB');
      const next = photoSlotToggle ? slotB : slotA;
      const prev = photoSlotToggle ? slotA : slotB;
      photoSlotToggle = !photoSlotToggle;
      next.onload = () => {
        next.classList.add('active');
        prev.classList.remove('active');
      };
      next.src = photo.url;
      currentPhotoCredit = (photo.caption ? (photo.caption + ' — ') : '') + (photo.guestName || 'Guest');
      updateStageStatusLine();
    }

    function syncPhotoWall(enabled, photos) {
      photoWallEnabled = !!enabled;
      photoList = Array.isArray(photos) ? photos : [];
      const nextSig = (photoWallEnabled ? '1' : '0') + '|' + photoList.map(p => p.id).join(',');
      if (nextSig !== photoSig) {
        photoSig = nextSig;
        clearInterval(photoTimer);
        photoTimer = null;
        if (photoWallEnabled && photoList.length > 0) {
          photoIndex = 0;
          showPhotoSlide(photoList[0]);
          if (photoList.length > 1) {
            photoTimer = setInterval(() => {
              if (!photoWallEnabled || photoList.length === 0) return;
              photoIndex = (photoIndex + 1) % photoList.length;
              showPhotoSlide(photoList[photoIndex]);
            }, 14000);
          }
        } else {
          document.getElementById('photoSlotA').classList.remove('active');
          document.getElementById('photoSlotB').classList.remove('active');
          currentPhotoCredit = '';
          updateStageStatusLine();
        }
      }
      updatePhotoWallOpacity();
    }

    function spawnReaction(emoji, guestName) {
      const layer = document.getElementById('reactionsLayer');
      if (!layer) return;
      while (layer.children.length >= 14) {
        layer.firstElementChild?.remove();
      }
      const el = document.createElement('div');
      el.className = 'reaction-bubble';
      el.style.left = (10 + Math.random() * 78).toFixed(1) + '%';
      el.style.setProperty('--drift', ((Math.random() - 0.5) * 90).toFixed(0) + 'px');
      const em = document.createElement('span');
      em.className = 'reaction-emoji';
      em.textContent = emoji;
      el.appendChild(em);
      if (guestName) {
        const who = document.createElement('span');
        who.className = 'reaction-who';
        who.textContent = guestName;
        el.appendChild(who);
      }
      el.addEventListener('animationend', () => el.remove());
      layer.appendChild(el);
    }

    function syncAnnouncement(message, expiresAtMs) {
      const banner = document.getElementById('announcementBanner');
      const textEl = document.getElementById('announcementText');
      clearTimeout(announcementHideTimer);
      if (message && String(message).trim()) {
        textEl.textContent = String(message).trim();
        banner.classList.add('visible');
        if (typeof expiresAtMs === 'number' && expiresAtMs > 0) {
          const remaining = Math.max(0, expiresAtMs - Date.now());
          announcementHideTimer = setTimeout(() => {
            banner.classList.remove('visible');
          }, remaining + 250);
        }
      } else {
        banner.classList.remove('visible');
      }
    }

    function syncStageArt(trackId, hasArtwork, artworkKey) {
      const art = document.getElementById('art');
      if (trackId && hasArtwork) {
        const nextUrl = '/api/artwork/' + encodeURIComponent(trackId) + '?v=' + encodeURIComponent(artworkKey || '');
        if (nextUrl !== lastArtUrl) {
          if (nextUrl === failedArtUrl && Date.now() < artRetryAfterMs) {
            return;
          }
          lastArtUrl = nextUrl;
          failedArtUrl = '';
          const token = ++artLoadToken;
          art.style.visibility = 'hidden';
          art.removeAttribute('src');
          const probe = new Image();
          probe.onload = () => {
            if (token !== artLoadToken) return;
            art.src = nextUrl;
            art.style.visibility = 'visible';
          };
          probe.onerror = () => {
            if (token !== artLoadToken) return;
            lastArtUrl = '';
            failedArtUrl = nextUrl;
            artRetryAfterMs = Date.now() + 2000;
            art.removeAttribute('src');
            art.style.visibility = 'hidden';
          };
          probe.src = nextUrl;
        }
      } else {
        artLoadToken++;
        lastArtUrl = '';
        failedArtUrl = '';
        art.removeAttribute('src');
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
          const dedPill = document.getElementById('dedicationPill');
          if (np && msg.dedication) {
            dedPill.textContent = '\u201C' + msg.dedication + '\u201D';
            dedPill.style.display = 'inline-block';
          } else {
            dedPill.style.display = 'none';
          }
          const qrGroup = document.getElementById('stageQrGroup');
          const qrCard = document.getElementById('stageQrCard');
          const wifiCard = document.getElementById('stageWifiQrCard');
          if (msg.showQrInStageView && msg.guestUrl) {
            qrGroup.style.display = 'flex';
            document.getElementById('stageQrUrl').textContent = msg.guestUrl;
            qrCard.style.display = 'flex';
            if (msg.hasWifiQr && msg.wifiSsid) {
              document.getElementById('stageWifiSsid').textContent = msg.wifiSsid;
              const wifiImg = document.getElementById('stageWifiQrImg');
              const desiredSrc = '/api/wifi-qr.svg?v=' + encodeURIComponent(msg.wifiQrKey || '');
              if (wifiImg.getAttribute('src') !== desiredSrc) {
                wifiImg.setAttribute('src', desiredSrc);
              }
              wifiCard.style.display = 'flex';
              document.getElementById('stageQrLabel').textContent = '2. Open Jukebox';
            } else {
              wifiCard.style.display = 'none';
              document.getElementById('stageQrLabel').textContent = 'Scan to Add Songs';
            }
          } else {
            qrGroup.style.display = 'none';
            qrCard.style.display = 'none';
            wifiCard.style.display = 'none';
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
          syncAnnouncement(msg.announcement, msg.announcementExpiresAtMs);
          syncPhotoWall(msg.photoWallEnabled, msg.photos || []);
          updateLyricsView();
        } else if (msg.type === 'reaction') {
          spawnReaction(msg.emoji || '🔥', msg.guestName || '');
        }
      };
      ws.onclose = () => setTimeout(connect, 2500);
    }
    renderUpNext([]);
    connect();
  </script>
</body>
</html>''';

  static const String hostHtml = r'''<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Guido's Jukebox — Host Console</title>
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
      --danger: #D9534F;
    }
    * { box-sizing: border-box; }
    html, body {
      margin: 0; padding: 0;
      min-height: 100vh; min-height: 100dvh;
      background: var(--bg); color: var(--text);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
    }
    header {
      position: sticky; top: 0; z-index: 20;
      background: var(--surface); border-bottom: 1px solid var(--border);
      padding: 12px 16px;
      display: flex; align-items: center; justify-content: space-between; gap: 10px;
    }
    header h1 { margin: 0; font-size: 16px; letter-spacing: -0.02em; }
    .hdr-right { display: flex; align-items: center; gap: 8px; flex-shrink: 0; }
    .pill {
      padding: 4px 9px; border-radius: 999px;
      background: var(--raised); border: 1px solid var(--border);
      font-size: 11px; font-weight: 700; color: var(--muted);
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      white-space: nowrap;
    }
    .wrap {
      max-width: 680px; margin: 0 auto;
      padding: 14px 16px 40px;
      display: flex; flex-direction: column; gap: 12px;
    }
    .card {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 12px; padding: 14px;
      display: flex; flex-direction: column; gap: 10px;
    }
    .card-title {
      font-size: 11px; font-weight: 700; letter-spacing: 0.08em;
      text-transform: uppercase; color: var(--muted);
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
    }
    .np-title { font-size: 16px; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .np-sub { font-size: 12.5px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .ctrl-grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; }
    .btn {
      background: var(--raised); border: 1px solid var(--border); color: var(--text);
      padding: 10px 10px; border-radius: 9px; font-size: 13px; font-weight: 600;
      cursor: pointer; text-align: center;
    }
    .btn:hover { border-color: var(--accent); }
    .btn.primary { background: var(--accent); border-color: var(--accent); color: #fff; }
    .btn.active { background: rgba(240, 90, 40, 0.18); border-color: var(--accent); color: var(--accent); }
    .btn.danger { color: var(--danger); border-color: rgba(217, 83, 79, 0.45); }
    .btn.sm { padding: 6px 8px; font-size: 11.5px; border-radius: 7px; }
    .slider-row { display: flex; align-items: center; gap: 10px; }
    .slider-row input[type="range"] { flex: 1; accent-color: var(--accent); }
    .slider-val {
      width: 44px; text-align: right;
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 12.5px; font-weight: 700; color: var(--text);
    }
    .input, select {
      width: 100%; background: var(--raised); border: 1px solid var(--border);
      color: var(--text); padding: 10px 12px; border-radius: 9px; font-size: 14px;
    }
    .preset-row { display: flex; flex-wrap: wrap; gap: 6px; }
    .chip {
      background: var(--raised); border: 1px solid var(--border); color: var(--text);
      padding: 5px 10px; border-radius: 999px; font-size: 12px; cursor: pointer;
    }
    .chip:hover { border-color: var(--accent); color: var(--accent); }
    .ann-active {
      background: rgba(240, 90, 40, 0.14); border: 1px solid rgba(240, 90, 40, 0.5);
      border-radius: 8px; padding: 8px 10px; font-size: 12.5px;
      display: flex; align-items: center; justify-content: space-between; gap: 8px;
    }
    .q-list { display: flex; flex-direction: column; gap: 8px; }
    .q-row {
      background: var(--raised); border: 1px solid var(--border);
      border-radius: 9px; padding: 9px 10px;
      display: flex; align-items: center; justify-content: space-between; gap: 8px;
    }
    .q-info { min-width: 0; flex: 1; }
    .q-title { font-size: 13.5px; font-weight: 600; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
    .q-sub { font-size: 11.5px; color: var(--muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; margin-top: 2px; }
    .q-actions { display: flex; align-items: center; gap: 4px; flex-shrink: 0; }
    .toggle-row {
      display: flex; align-items: center; justify-content: space-between; gap: 12px;
      padding: 4px 0; font-size: 13.5px;
    }
    .toggle-row input[type="checkbox"] { width: 18px; height: 18px; accent-color: var(--accent); }
    .login-card { max-width: 380px; margin: 12vh auto 0; }
    .err { color: var(--danger); font-size: 12.5px; min-height: 16px; }
    .hidden { display: none !important; }
    .toast {
      position: fixed; bottom: 16px; left: 50%; transform: translateX(-50%);
      background: var(--raised); border: 1px solid var(--accent); color: var(--text);
      padding: 9px 14px; border-radius: 9px; font-size: 12.5px; display: none; z-index: 50;
    }
    .photo-thumb {
      width: 52px; height: 52px; object-fit: cover; border-radius: 7px;
      border: 1px solid var(--border); flex-shrink: 0; cursor: pointer;
      transition: border-color 140ms ease, transform 140ms ease;
    }
    .photo-thumb:hover { border-color: var(--accent); transform: scale(1.05); }
    .photo-lightbox {
      position: fixed; inset: 0; z-index: 80;
      background: rgba(0, 0, 0, 0.88);
      display: flex; align-items: center; justify-content: center;
      padding: 16px;
    }
    .photo-lightbox-card {
      background: var(--surface); border: 1px solid var(--border);
      border-radius: 14px; padding: 14px;
      max-width: min(96vw, 960px); max-height: 92vh;
      display: flex; flex-direction: column; gap: 10px;
    }
    .photo-lightbox-head {
      display: flex; align-items: center; justify-content: space-between; gap: 12px;
    }
    .photo-lightbox-img {
      max-width: 90vw; max-height: 70vh;
      object-fit: contain; border-radius: 9px; background: #000;
      display: block; margin: 0 auto;
    }
    .photo-lightbox-actions {
      display: flex; justify-content: flex-end; gap: 8px;
    }
  </style>
</head>
<body>
  <header>
    <h1>Host Console</h1>
    <div class="hdr-right">
      <span class="pill" id="guestCountPill">0 guests</span>
      <button class="btn sm hidden" id="reloadBtn" type="button">Reload</button>
      <button class="btn sm hidden" id="lockBtn" type="button">Lock</button>
    </div>
  </header>

  <div class="wrap">
    <form class="card login-card" id="loginCard">
      <div class="card-title">Host Authentication</div>
      <div style="font-size:13.5px;color:var(--muted);line-height:1.45;">
        Enter your Host PIN to control playback, speech ducking, queue order, and TV announcements.
      </div>
      <input id="pinInput" class="input" type="password" inputmode="numeric" placeholder="Host PIN" autocomplete="current-password" />
      <div class="err" id="loginErr"></div>
      <button type="submit" class="btn primary">Unlock Host Console</button>
    </form>

    <div id="consoleView" class="hidden" style="display:flex;flex-direction:column;gap:12px;">
      <section class="card">
        <div class="card-title">Now Playing</div>
        <div>
          <div class="np-title" id="npTitle">Nothing playing</div>
          <div class="np-sub" id="npSub">Ready to start</div>
        </div>
        <div class="ctrl-grid" style="grid-template-columns:auto 1fr 1fr;">
          <button class="btn" id="backBtn" type="button" title="Crossfade back to previous song (keeps queue intact)" disabled>&laquo; Back</button>
          <button class="btn primary" id="playPauseBtn" type="button">Play</button>
          <button class="btn" id="skipBtn" type="button">Blend Next</button>
        </div>
        <div class="ctrl-grid" style="grid-template-columns:repeat(3,1fr);">
          <button class="btn" id="duckBtn" type="button">Duck 15%</button>
          <button class="btn" id="karaokeBtn" type="button">Karaoke</button>
          <button class="btn" id="photoWallBtn" type="button">Photo Wall</button>
        </div>
        <div>
          <div class="card-title" style="margin-bottom:6px;">Master Volume</div>
          <div class="slider-row">
            <input id="volSlider" type="range" min="0" max="100" step="1" value="85" />
            <span class="slider-val" id="volLabel">85%</span>
          </div>
        </div>
        <div>
          <div class="card-title" style="margin-bottom:6px;">Safe Volume Ceiling</div>
          <div class="slider-row">
            <input id="ceilSlider" type="range" min="30" max="100" step="5" value="100" />
            <span class="slider-val" id="ceilLabel">100%</span>
          </div>
        </div>
      </section>

      <section class="card">
        <div class="card-title">TV Announcement (/stage)</div>
        <input id="annInput" class="input" type="text" maxlength="160" placeholder="e.g. Food is ready in the kitchen!" />
        <div class="preset-row">
          <button type="button" class="chip" data-msg="Food is ready!">Food is ready!</button>
          <button type="button" class="chip" data-msg="Cake time!">Cake time!</button>
          <button type="button" class="chip" data-msg="Cheers everyone!">Cheers!</button>
          <button type="button" class="chip" data-msg="Quick toast — eyes up!">Toast!</button>
        </div>
        <label class="toggle-row" style="font-size:12.5px;color:var(--muted);">
          <span>Duck music while announcement is shown</span>
          <input id="annDuckChk" type="checkbox" />
        </label>
        <div style="display:flex;gap:8px;align-items:center;">
          <select id="annDurationSelect" style="width:138px;flex-shrink:0;" title="Announcement duration">
            <option value="5">5 sec</option>
            <option value="10">10 sec</option>
            <option value="15" selected>15 sec</option>
            <option value="20">20 sec</option>
            <option value="30">30 sec</option>
            <option value="45">45 sec</option>
            <option value="60">60 sec</option>
            <option value="120">2 min</option>
            <option value="0">Until cleared</option>
          </select>
          <button id="annSendBtn" type="button" class="btn primary" style="flex:1;">Send to TV</button>
          <button id="annClearBtn" type="button" class="btn">Clear</button>
        </div>
        <div id="annActiveBox" class="ann-active hidden">
          <span id="annActiveText" style="min-width:0;overflow:hidden;text-overflow:ellipsis;"></span>
          <button id="annClearInline" type="button" class="btn sm danger">Hide</button>
        </div>
      </section>

      <section class="card">
        <div class="card-title">Soundboard Jingles</div>
        <div class="ctrl-grid" style="grid-template-columns:repeat(2,1fr);" id="soundboardCard">
          <button type="button" class="btn" data-jingle="chime">Chime</button>
          <button type="button" class="btn" data-jingle="fanfare">Fanfare</button>
          <button type="button" class="btn" data-jingle="drumroll">Drumroll</button>
          <button type="button" class="btn" data-jingle="airhorn">Party Horn</button>
        </div>
        <label class="toggle-row" style="font-size:12.5px;color:var(--muted);">
          <span>Duck music briefly during jingle</span>
          <input id="sbDuckChk" type="checkbox" checked />
        </label>
      </section>

      <section class="card hidden" id="photosCard">
        <div style="display:flex;align-items:center;justify-content:space-between;gap:10px;">
          <div class="card-title">Party Photo Wall</div>
          <label style="display:inline-flex;align-items:center;gap:6px;font-size:12px;color:var(--muted);cursor:pointer;">
            <input id="photosCardWallChk" type="checkbox" style="width:16px;height:16px;accent-color:var(--accent);" />
            <span>Show on TV</span>
          </label>
        </div>
        <div id="photosList" class="q-list"></div>
      </section>

      <section class="card hidden" id="wishListCard">
        <div class="card-title">Song Wish List</div>
        <div id="wishListBody" class="q-list"></div>
      </section>

      <section class="card hidden" id="pendingUploadsCard">
        <div class="card-title">Pending Guest Uploads</div>
        <div id="pendingUploadsList" class="q-list"></div>
      </section>

      <section class="card">
        <div class="card-title">Up Next Queue</div>
        <div id="queueList" class="q-list"></div>
      </section>

      <section class="card">
        <div class="card-title">Quick Party Settings</div>
        <label class="toggle-row">
          <span>Auto-DJ Fallback</span>
          <input id="autoDjChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Allow Guest Phone Uploads</span>
          <input id="uploadsChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Require Approval for Uploads</span>
          <input id="reqApprovalChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Loudness Normalization (EBU R128)</span>
          <input id="loudnessNormChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Allow Guest Song Wish List</span>
          <input id="wishlistChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Auto-Fetch Wish List (yt-dlp)</span>
          <input id="wishlistAutoChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Live Guest Reactions (/stage)</span>
          <input id="reactionsChk" type="checkbox" />
        </label>
        <label class="toggle-row">
          <span>Party Photo Wall on TV (/stage)</span>
          <input id="photoWallChk" type="checkbox" />
        </label>
        <div>
          <div class="card-title" style="margin:6px 0;">Party Mood (Auto-DJ)</div>
          <select id="moodSelect">
            <option value="">Default Auto-DJ</option>
          </select>
        </div>
        <div>
          <div class="card-title" style="margin:6px 0;">Auto-DJ Preferred Genre</div>
          <select id="genreSelect">
            <option value="">Any Genre (All Tracks)</option>
          </select>
        </div>
        <div style="display:grid;grid-template-columns:repeat(3,1fr);gap:8px;margin-top:4px;">
          <div>
            <div class="card-title" style="margin-bottom:4px;">Max Length</div>
            <select id="maxDurSelect">
              <option value="0">Off</option>
              <option value="5">5m</option>
              <option value="8">8m</option>
              <option value="10">10m</option>
              <option value="15">15m</option>
            </select>
          </div>
          <div>
            <div class="card-title" style="margin-bottom:4px;">Cap / Guest</div>
            <select id="maxQueueSelect">
              <option value="0">Off</option>
              <option value="2">2</option>
              <option value="3">3</option>
              <option value="4">4</option>
              <option value="5">5</option>
              <option value="8">8</option>
            </select>
          </div>
          <div>
            <div class="card-title" style="margin-bottom:4px;">Vote Skip</div>
            <select id="skipThreshSelect">
              <option value="0">Off</option>
              <option value="2">2</option>
              <option value="3">3</option>
              <option value="4">4</option>
              <option value="5">5</option>
            </select>
          </div>
        </div>
      </section>

      <section class="card">
        <div class="card-title">Party Session Recap &amp; Export</div>
        <div style="font-size:13px;color:var(--muted);" id="sessionSummaryText">0 tracks played this session</div>
        <div style="display:flex;flex-wrap:wrap;gap:8px;">
          <button type="button" class="btn" id="exportM3uBtn" style="flex:1;">Export M3U</button>
          <button type="button" class="btn" id="exportCsvBtn" style="flex:1;">Export CSV</button>
          <button type="button" class="btn danger" id="resetSessionBtn">New Session</button>
        </div>
      </section>
    </div>
  </div>

  <div id="photoLightbox" class="photo-lightbox hidden" role="dialog" aria-modal="true" aria-labelledby="photoLightboxTitle">
    <div class="photo-lightbox-card">
      <div class="photo-lightbox-head">
        <div style="min-width:0;flex:1;">
          <div class="q-title" id="photoLightboxTitle" style="font-size:15px;">Party photo</div>
          <div class="q-sub" id="photoLightboxSub"></div>
        </div>
        <button id="photoLightboxCloseBtn" type="button" class="btn sm" aria-label="Close preview">&times;</button>
      </div>
      <img id="photoLightboxImg" class="photo-lightbox-img" alt="Enlarged party photo" />
      <div class="photo-lightbox-actions">
        <button id="photoLightboxApproveBtn" type="button" class="btn primary hidden">Approve for TV</button>
        <button id="photoLightboxDeleteBtn" type="button" class="btn danger">Delete</button>
      </div>
    </div>
  </div>

  <div class="toast" id="toast"></div>

  <script>
    const tokenKey = 'gj_host_token';
    let hostToken = localStorage.getItem(tokenKey) || '';
    let volTimer = null;
    let ceilTimer = null;

    function esc(s) {
      return String(s).replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
    }

    function showToast(msg) {
      const el = document.getElementById('toast');
      el.textContent = msg;
      el.style.display = 'block';
      clearTimeout(window._ht);
      window._ht = setTimeout(() => el.style.display = 'none', 2600);
    }

    function setLoggedIn(loggedIn) {
      document.getElementById('loginCard').classList.toggle('hidden', loggedIn);
      document.getElementById('consoleView').classList.toggle('hidden', !loggedIn);
      document.getElementById('reloadBtn').classList.toggle('hidden', !loggedIn);
      document.getElementById('lockBtn').classList.toggle('hidden', !loggedIn);
    }

    async function hostFetch(url, opts = {}) {
      const headers = Object.assign({}, opts.headers || {}, {
        'Authorization': 'Bearer ' + hostToken,
      });
      const res = await fetch(url, Object.assign({}, opts, { headers }));
      if (res.status === 401) {
        hostToken = '';
        localStorage.removeItem(tokenKey);
        setLoggedIn(false);
        document.getElementById('loginErr').textContent = 'Session expired. Enter Host PIN again.';
        throw new Error('Unauthorized');
      }
      return res;
    }

    function renderState(s) {
      document.getElementById('guestCountPill').textContent = (s.connectedGuests || 0) + ' guests';
      const np = s.currentTrack;
      document.getElementById('npTitle').textContent = np ? np.title : 'Nothing playing';
      document.getElementById('npSub').textContent = np
        ? (np.artist + (s.requestedBy ? ' • ' + s.requestedBy : ''))
        : 'Press Play or let a guest queue a song';

      const playBtn = document.getElementById('playPauseBtn');
      playBtn.textContent = s.isPlaying ? 'Pause' : 'Play';
      playBtn.classList.toggle('primary', !s.isPlaying);
      document.getElementById('backBtn').disabled = !s.canSkipBack;

      const duckBtn = document.getElementById('duckBtn');
      duckBtn.textContent = s.isDucked ? 'Ducked (On)' : 'Duck 15%';
      duckBtn.classList.toggle('active', !!s.isDucked);

      const karBtn = document.getElementById('karaokeBtn');
      karBtn.textContent = s.karaokeProcessing
        ? 'Karaoke...'
        : (s.karaokeEnabled ? 'Karaoke (On)' : 'Karaoke');
      karBtn.classList.toggle('active', !!s.karaokeEnabled);
      karBtn.disabled = !!s.karaokeProcessing;

      const ceilPct = Math.round((s.maxVolumeCeiling ?? 1) * 100);
      const volPct = Math.round((s.volume ?? 0.85) * 100);
      const volSlider = document.getElementById('volSlider');
      volSlider.max = String(ceilPct);
      volSlider.value = String(Math.min(volPct, ceilPct));
      document.getElementById('volLabel').textContent = Math.min(volPct, ceilPct) + '%';
      document.getElementById('ceilSlider').value = String(ceilPct);
      document.getElementById('ceilLabel').textContent = ceilPct + '%';

      document.getElementById('autoDjChk').checked = !!s.autoDjEnabled;
      document.getElementById('uploadsChk').checked = !!s.guestUploadsEnabled;
      document.getElementById('reqApprovalChk').checked = !!s.requireUploadApproval;
      document.getElementById('loudnessNormChk').checked = s.loudnessNormEnabled !== false;
      document.getElementById('wishlistChk').checked = s.wishlistEnabled !== false;
      document.getElementById('wishlistAutoChk').checked = !!s.wishlistAutoFetch;
      document.getElementById('reactionsChk').checked = s.reactionsEnabled !== false;
      const wallOn = s.photoWallEnabled !== false;
      document.getElementById('photoWallChk').checked = wallOn;
      document.getElementById('photosCardWallChk').checked = wallOn;
      const pwBtn = document.getElementById('photoWallBtn');
      pwBtn.classList.toggle('active', wallOn);
      pwBtn.textContent = wallOn ? 'Photo Wall: On' : 'Photo Wall: Off';

      const photosCard = document.getElementById('photosCard');
      const photosList = document.getElementById('photosList');
      const photos = s.partyPhotos || [];
      window._partyPhotos = photos;
      if (window._activeLightboxPhotoId) {
        const curPh = photos.find(p => p.id === window._activeLightboxPhotoId);
        if (curPh) {
          syncPhotoLightboxMeta(curPh);
        } else {
          closePhotoLightbox();
        }
      }
      if (photos.length > 0) {
        photosCard.classList.remove('hidden');
        photosList.innerHTML = photos.map(ph => `
          <div class="q-row">
            <img class="photo-thumb" data-pact="view" data-pid="${esc(ph.id)}" ${ph.approved ? `src="${esc(ph.url)}"` : `data-pending-photo="${esc(ph.id)}" src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"`} alt="${esc(ph.caption || 'Party photo')}" title="Click to enlarge" />
            <div class="q-info" data-pact="view" data-pid="${esc(ph.id)}" style="cursor:pointer;" title="Click to enlarge">
              <div class="q-title">${esc(ph.caption || 'Party photo')}</div>
              <div class="q-sub">${esc(ph.guestName || 'Guest')} • <span style="color:${ph.approved ? 'var(--ok)' : 'var(--accent)'};font-weight:700;">${ph.approved ? 'LIVE' : 'PENDING'}</span></div>
            </div>
            <div class="q-actions">
              ${!ph.approved ? `<button type="button" class="btn sm primary" data-pact="approve" data-pid="${esc(ph.id)}">Approve</button>` : ''}
              <button type="button" class="btn sm danger" data-pact="del" data-pid="${esc(ph.id)}">&times;</button>
            </div>
          </div>
        `).join('');
        photos.filter(ph => !ph.approved).forEach(ph => hydratePendingPhotoThumb(ph.id));
      } else {
        photosCard.classList.add('hidden');
      }

      const wishCard = document.getElementById('wishListCard');
      const wishBody = document.getElementById('wishListBody');
      const activeWishes = (s.wishList || []).filter(w => w.status === 'pending' || w.status === 'fetching' || w.status === 'failed');
      if (activeWishes.length > 0) {
        wishCard.classList.remove('hidden');
        const sig = activeWishes.map(w => `${w.id}:${w.status}:${w.errorMessage || ''}:${w.query}`).join('|');
        const hasFocusedInput = wishBody.contains(document.activeElement) && document.activeElement.tagName === 'INPUT';
        if (sig !== window._lastWishSig && !hasFocusedInput) {
          window._lastWishSig = sig;
          wishBody.innerHTML = activeWishes.map(w => `
            <div class="q-row" style="flex-direction:column;align-items:stretch;gap:6px;">
              <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;">
                <div class="q-sub" style="margin:0;">${esc(w.guestName)} • ${esc(w.status.toUpperCase())}${w.errorMessage ? ' • <span style="color:var(--danger);">' + esc(w.errorMessage) + '</span>' : ''}</div>
                <button type="button" class="btn sm danger" data-wact="del" data-wid="${w.id}">&times;</button>
              </div>
              <div style="display:flex;gap:6px;align-items:center;">
                <input type="text" class="input" data-wq="${w.id}" value="${esc(window._wishDrafts[w.id] ?? w.query)}" style="padding:7px 9px;font-size:12.5px;flex:1;" placeholder="Edit search query..." />
                <button type="button" class="btn sm primary" data-wact="search" data-wid="${w.id}" ${w.status === 'fetching' ? 'disabled' : ''}>Search</button>
              </div>
              <div id="wishRes_${w.id}" class="q-list" style="gap:4px;"></div>
            </div>
          `).join('');
          for (const w of activeWishes) {
            renderWishCandidates(w.id);
          }
        }
      } else {
        window._lastWishSig = '';
        wishCard.classList.add('hidden');
      }
      document.getElementById('maxDurSelect').value = String(s.maxTrackDurationMinutes ?? 8);
      document.getElementById('maxQueueSelect').value = String(s.maxGuestQueueSize ?? 4);
      document.getElementById('skipThreshSelect').value = String(s.voteToSkipThreshold ?? 0);
      document.getElementById('sessionSummaryText').textContent = (s.sessionPlayedCount || 0) + ' track(s) played this session';

      const moodSel = document.getElementById('moodSelect');
      const curMood = s.activePartyMoodId || '';
      const moodOpts = ['<option value="">Default Auto-DJ</option>'];
      for (const m of (s.partyMoods || [])) {
        const sel = curMood === m.id ? ' selected' : '';
        moodOpts.push(`<option value="${esc(m.id)}"${sel}>${esc(m.name)}</option>`);
      }
      moodSel.innerHTML = moodOpts.join('');

      const pendCard = document.getElementById('pendingUploadsCard');
      const pendList = document.getElementById('pendingUploadsList');
      const pending = s.pendingUploads || [];
      if (pending.length > 0) {
        pendCard.classList.remove('hidden');
        pendList.innerHTML = pending.map(u => `
          <div class="q-row">
            <div class="q-info">
              <div class="q-title">${esc(u.track.title)}</div>
              <div class="q-sub">${esc(u.track.artist)} • Uploaded by ${esc(u.guestName)}</div>
            </div>
            <div class="q-actions">
              <button type="button" class="btn sm primary" data-uact="approve" data-uid="${esc(u.id)}">Approve</button>
              <button type="button" class="btn sm danger" data-uact="reject" data-uid="${esc(u.id)}">Reject</button>
            </div>
          </div>
        `).join('');
      } else {
        pendCard.classList.add('hidden');
      }

      const genreSel = document.getElementById('genreSelect');
      const curGenre = s.autoDjPreferredGenre || '';
      const opts = ['<option value="">Any Genre (All Tracks)</option>'];
      const seen = new Set(['']);
      for (const g of (s.genres || [])) {
        seen.add(g.genre.toLowerCase());
        const sel = curGenre.toLowerCase() === g.genre.toLowerCase() ? ' selected' : '';
        opts.push(`<option value="${esc(g.genre)}"${sel}>${esc(g.genre)} (${g.count})</option>`);
      }
      if (curGenre && !seen.has(curGenre.toLowerCase())) {
        opts.push(`<option value="${esc(curGenre)}" selected>${esc(curGenre)}</option>`);
      }
      genreSel.innerHTML = opts.join('');

      const annBox = document.getElementById('annActiveBox');
      if (s.announcement) {
        document.getElementById('annActiveText').textContent = 'Live: ' + s.announcement;
        annBox.classList.remove('hidden');
      } else {
        annBox.classList.add('hidden');
      }

      const qList = document.getElementById('queueList');
      const queue = s.queue || [];
      if (queue.length === 0) {
        qList.innerHTML = '<div style="font-size:13px;color:var(--muted);">Queue is empty (Auto-DJ will handle playback).</div>';
      } else {
        qList.innerHTML = queue.map((e, i) => `
          <div class="q-row">
            <div class="q-info">
              <div class="q-title">${i + 1}. ${esc(e.track.title)}</div>
              <div class="q-sub">${esc(e.track.artist)} • ${esc(e.guestName)} • &#9650;${e.voteScore}</div>
            </div>
            <div class="q-actions">
              <button type="button" class="btn sm" data-act="up" data-id="${esc(e.id)}" ${i === 0 ? 'disabled' : ''} title="Move up">&uarr;</button>
              <button type="button" class="btn sm" data-act="down" data-id="${esc(e.id)}" ${i === queue.length - 1 ? 'disabled' : ''} title="Move down">&darr;</button>
              <button type="button" class="btn sm" data-act="top" data-id="${esc(e.id)}" ${i === 0 ? 'disabled' : ''} title="Play next">Top</button>
              <button type="button" class="btn sm danger" data-act="del" data-id="${esc(e.id)}" title="Remove">&times;</button>
            </div>
          </div>
        `).join('');
      }
    }

    async function refreshHostState() {
      if (!hostToken) return;
      const res = await hostFetch('/api/host/state');
      if (res.ok) renderState(await res.json());
    }

    document.getElementById('loginCard').addEventListener('submit', async (ev) => {
      ev.preventDefault();
      const pin = document.getElementById('pinInput').value.trim();
      const errEl = document.getElementById('loginErr');
      errEl.textContent = '';
      try {
        const res = await fetch('/api/host/auth', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ pin })
        });
        const data = await res.json();
        if (!res.ok || !data.token) {
          errEl.textContent = data.error || 'Could not sign in.';
          return;
        }
        hostToken = data.token;
        localStorage.setItem(tokenKey, hostToken);
        document.getElementById('pinInput').value = '';
        setLoggedIn(true);
        await refreshHostState();
      } catch (_) {
        errEl.textContent = 'Could not reach jukebox.';
      }
    });

    window._hostPhotoBlobUrls = {};
    async function loadProtectedPhotoUrl(pid) {
      if (window._hostPhotoBlobUrls[pid]) return window._hostPhotoBlobUrls[pid];
      const res = await hostFetch('/api/host/photos/' + encodeURIComponent(pid) + '/image');
      if (!res.ok) return null;
      const blob = await res.blob();
      const url = URL.createObjectURL(blob);
      window._hostPhotoBlobUrls[pid] = url;
      return url;
    }
    function revokeAllPhotoBlobUrls() {
      Object.values(window._hostPhotoBlobUrls).forEach(u => { try { URL.revokeObjectURL(u); } catch (_) {} });
      window._hostPhotoBlobUrls = {};
    }
    async function hydratePendingPhotoThumb(pid) {
      try {
        const url = await loadProtectedPhotoUrl(pid);
        if (!url) return;
        document.querySelectorAll('img[data-pending-photo]').forEach(img => {
          if (img.dataset.pendingPhoto === pid) img.src = url;
        });
        if (window._activeLightboxPhotoId === pid) {
          document.getElementById('photoLightboxImg').src = url;
        }
      } catch (_) {}
    }

    document.getElementById('lockBtn').onclick = () => {
      if (hostToken) {
        fetch('/api/host/logout', {
          method: 'POST',
          headers: { 'Authorization': 'Bearer ' + hostToken }
        }).catch(() => {});
      }
      revokeAllPhotoBlobUrls();
      hostToken = '';
      localStorage.removeItem(tokenKey);
      setLoggedIn(false);
    };
    document.getElementById('reloadBtn').onclick = () => refreshHostState().then(() => showToast('Updated')).catch(() => {});

    async function sendPlayback(payload) {
      const res = await hostFetch('/api/host/playback', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(payload)
      });
      if (res.ok) renderState(await res.json());
    }

    document.getElementById('backBtn').onclick = () => sendPlayback({ action: 'back' }).catch(() => {});
    document.getElementById('playPauseBtn').onclick = () => sendPlayback({ action: 'play_pause' }).catch(() => {});
    document.getElementById('skipBtn').onclick = () => sendPlayback({ action: 'skip' }).catch(() => {});
    document.getElementById('duckBtn').onclick = () => sendPlayback({ action: 'duck' }).catch(() => {});
    document.getElementById('karaokeBtn').onclick = () => sendPlayback({ action: 'karaoke' }).catch(() => {});

    document.getElementById('volSlider').addEventListener('input', (ev) => {
      const pct = Number(ev.target.value);
      document.getElementById('volLabel').textContent = pct + '%';
      clearTimeout(volTimer);
      volTimer = setTimeout(() => sendPlayback({ action: 'volume', value: pct / 100 }).catch(() => {}), 80);
    });
    document.getElementById('ceilSlider').addEventListener('input', (ev) => {
      const pct = Number(ev.target.value);
      document.getElementById('ceilLabel').textContent = pct + '%';
      clearTimeout(ceilTimer);
      ceilTimer = setTimeout(() => sendPlayback({ action: 'max_volume', value: pct / 100 }).catch(() => {}), 120);
    });

    document.querySelectorAll('.chip[data-msg]').forEach(chip => {
      chip.onclick = () => {
        document.getElementById('annInput').value = chip.dataset.msg;
      };
    });
    const savedAnnDur = localStorage.getItem('gj_ann_duration');
    if (savedAnnDur !== null) {
      document.getElementById('annDurationSelect').value = savedAnnDur;
    }
    document.getElementById('annDurationSelect').onchange = (ev) => {
      localStorage.setItem('gj_ann_duration', ev.target.value);
    };
    document.getElementById('annSendBtn').onclick = async () => {
      const msg = document.getElementById('annInput').value.trim();
      if (!msg) return;
      const duckAudio = document.getElementById('annDuckChk').checked;
      const durationSec = Number(document.getElementById('annDurationSelect').value);
      const res = await hostFetch('/api/host/announce', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ message: msg, durationSec, duckAudio })
      });
      if (res.ok) {
        renderState(await res.json());
        showToast(durationSec === 0 ? 'Pinned on TV stage!' : ('Sent to TV stage (' + durationSec + 's)!'));
      }
    };
    async function clearAnn() {
      const res = await hostFetch('/api/host/announce', { method: 'DELETE' });
      if (res.ok) renderState(await res.json());
    }
    document.getElementById('annClearBtn').onclick = () => clearAnn().catch(() => {});
    document.getElementById('annClearInline').onclick = () => clearAnn().catch(() => {});

    document.getElementById('queueList').addEventListener('click', async (ev) => {
      const btn = ev.target.closest('button[data-act]');
      if (!btn) return;
      const id = btn.dataset.id;
      const act = btn.dataset.act;
      if (act === 'del') {
        const res = await hostFetch('/api/host/queue/' + encodeURIComponent(id), { method: 'DELETE' });
        if (res.ok) renderState(await res.json());
      } else {
        const res = await hostFetch('/api/host/queue/' + encodeURIComponent(id) + '/move', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ direction: act })
        });
        if (res.ok) renderState(await res.json());
      }
    });

    async function saveQuickSettings(patch) {
      const res = await hostFetch('/api/host/settings', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(patch)
      });
      if (res.ok) renderState(await res.json());
    }
    document.getElementById('autoDjChk').onchange = (ev) => saveQuickSettings({ autoDjEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('uploadsChk').onchange = (ev) => saveQuickSettings({ guestUploadsEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('reqApprovalChk').onchange = (ev) => saveQuickSettings({ requireUploadApproval: ev.target.checked }).catch(() => {});
    document.getElementById('loudnessNormChk').onchange = (ev) => saveQuickSettings({ loudnessNormEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('wishlistChk').onchange = (ev) => saveQuickSettings({ wishlistEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('wishlistAutoChk').onchange = (ev) => saveQuickSettings({ wishlistAutoFetch: ev.target.checked }).catch(() => {});
    document.getElementById('reactionsChk').onchange = (ev) => saveQuickSettings({ reactionsEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('photoWallChk').onchange = (ev) => saveQuickSettings({ photoWallEnabled: ev.target.checked }).catch(() => {});
    document.getElementById('photosCardWallChk').onchange = (ev) => {
      saveQuickSettings({ photoWallEnabled: ev.target.checked })
        .then(() => showToast(ev.target.checked ? 'Photo Wall enabled on TV' : 'Photo Wall disabled on TV'))
        .catch(() => {});
    };
    document.getElementById('photoWallBtn').onclick = () => {
      const next = !document.getElementById('photoWallChk').checked;
      saveQuickSettings({ photoWallEnabled: next })
        .then(() => showToast(next ? 'Photo Wall enabled on TV' : 'Photo Wall disabled on TV'))
        .catch(() => {});
    };

    document.getElementById('soundboardCard').addEventListener('click', async (ev) => {
      const btn = ev.target.closest('button[data-jingle]');
      if (!btn) return;
      const jingleId = btn.dataset.jingle;
      const duckAudio = document.getElementById('sbDuckChk').checked;
      btn.disabled = true;
      try {
        const res = await hostFetch('/api/host/soundboard', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ jingleId, duckAudio })
        });
        if (res.ok) {
          const data = await res.json();
          renderState(data);
          showToast(data.ok ? ('Played ' + btn.textContent) : 'Soundboard unavailable');
        }
      } catch (_) {
        showToast('Could not play jingle');
      } finally {
        btn.disabled = false;
      }
    });

    window._partyPhotos = [];
    window._activeLightboxPhotoId = null;
    function syncPhotoLightboxMeta(ph) {
      document.getElementById('photoLightboxTitle').textContent = ph.caption || 'Party photo';
      document.getElementById('photoLightboxSub').textContent =
        (ph.guestName || 'Guest') + ' • ' + (ph.approved ? 'LIVE' : 'PENDING');
      document.getElementById('photoLightboxApproveBtn').classList.toggle('hidden', !!ph.approved);
    }
    function openPhotoLightbox(pid) {
      const ph = (window._partyPhotos || []).find(p => p.id === pid);
      if (!ph) return;
      window._activeLightboxPhotoId = pid;
      const img = document.getElementById('photoLightboxImg');
      if (ph.approved) {
        img.src = ph.url;
      } else {
        img.src = window._hostPhotoBlobUrls[pid] || '';
        hydratePendingPhotoThumb(pid);
      }
      syncPhotoLightboxMeta(ph);
      document.getElementById('photoLightbox').classList.remove('hidden');
    }
    function closePhotoLightbox() {
      window._activeLightboxPhotoId = null;
      document.getElementById('photoLightbox').classList.add('hidden');
    }
    document.getElementById('photoLightboxCloseBtn').onclick = closePhotoLightbox;
    document.getElementById('photoLightbox').addEventListener('click', (ev) => {
      if (ev.target.id === 'photoLightbox') closePhotoLightbox();
    });
    document.addEventListener('keydown', (ev) => {
      if (ev.key === 'Escape' && window._activeLightboxPhotoId) closePhotoLightbox();
    });
    document.getElementById('photoLightboxApproveBtn').onclick = async () => {
      const pid = window._activeLightboxPhotoId;
      if (!pid) return;
      const res = await hostFetch('/api/host/photos/' + encodeURIComponent(pid) + '/approve', { method: 'POST' });
      if (res.ok) { renderState(await res.json()); showToast('Photo approved for TV'); }
    };
    document.getElementById('photoLightboxDeleteBtn').onclick = async () => {
      const pid = window._activeLightboxPhotoId;
      if (!pid) return;
      const res = await hostFetch('/api/host/photos/' + encodeURIComponent(pid), { method: 'DELETE' });
      if (res.ok) { closePhotoLightbox(); renderState(await res.json()); showToast('Photo removed'); }
    };

    document.getElementById('photosList').addEventListener('click', async (ev) => {
      const target = ev.target.closest('[data-pact]');
      if (!target) return;
      const pid = target.dataset.pid;
      const act = target.dataset.pact;
      if (act === 'view') {
        openPhotoLightbox(pid);
      } else if (act === 'approve') {
        const res = await hostFetch('/api/host/photos/' + encodeURIComponent(pid) + '/approve', { method: 'POST' });
        if (res.ok) { renderState(await res.json()); showToast('Photo approved for TV'); }
      } else if (act === 'del') {
        const res = await hostFetch('/api/host/photos/' + encodeURIComponent(pid), { method: 'DELETE' });
        if (res.ok) { renderState(await res.json()); showToast('Photo removed'); }
      }
    });

    window._wishDrafts = {};
    window._wishCandidates = {};
    function fmtDurSec(sec) {
      if (!sec || sec <= 0) return '?:??';
      return Math.floor(sec / 60) + ':' + String(sec % 60).padStart(2, '0');
    }
    function renderWishCandidates(wid) {
      const box = document.getElementById('wishRes_' + wid);
      if (!box) return;
      const list = window._wishCandidates[wid] || [];
      if (list.length === 0) { box.innerHTML = ''; return; }
      box.innerHTML = list.map((c, idx) => `
        <div style="display:flex;align-items:center;justify-content:space-between;gap:8px;padding:6px 8px;border-radius:7px;background:var(--surface);border:1px solid var(--border);">
          <div style="min-width:0;flex:1;">
            <div style="font-size:12px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;">${esc(c.title)}</div>
            <div style="font-size:10.5px;color:var(--muted);">${esc(c.channel || '')} • ${fmtDurSec(c.durationSec)}</div>
          </div>
          <button type="button" class="btn sm primary" data-wact="pick" data-wid="${wid}" data-cidx="${idx}">Pick</button>
        </div>
      `).join('');
    }
    document.getElementById('wishListBody').addEventListener('input', (ev) => {
      const inp = ev.target.closest('input[data-wq]');
      if (inp) window._wishDrafts[inp.dataset.wq] = inp.value;
    });
    document.getElementById('wishListBody').addEventListener('click', async (ev) => {
      const btn = ev.target.closest('button[data-wact]');
      if (!btn) return;
      const wid = btn.dataset.wid;
      const act = btn.dataset.wact;
      if (act === 'search') {
        const inp = document.querySelector(`input[data-wq="${wid}"]`);
        const query = (inp ? inp.value : (window._wishDrafts[wid] || '')).trim();
        if (!query) return;
        btn.disabled = true;
        btn.textContent = '...';
        const res = await hostFetch('/api/host/wishlist/search', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ query })
        });
        btn.disabled = false;
        btn.textContent = 'Search';
        if (res.ok) {
          const data = await res.json();
          window._wishCandidates[wid] = data.candidates || [];
          renderWishCandidates(wid);
          if (data.error && (!data.candidates || data.candidates.length === 0)) {
            showToast(data.error);
          }
        }
      } else if (act === 'pick') {
        const cidx = Number(btn.dataset.cidx);
        const cand = (window._wishCandidates[wid] || [])[cidx];
        if (!cand) return;
        const inp = document.querySelector(`input[data-wq="${wid}"]`);
        const query = (inp ? inp.value : '').trim();
        btn.disabled = true;
        btn.textContent = '...';
        window._wishCandidates[wid] = [];
        window._lastWishSig = '';
        const res = await hostFetch('/api/host/wishlist/' + encodeURIComponent(wid) + '/fetch', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ query, url: cand.url, title: cand.title })
        });
        if (res.ok) {
          const data = await res.json();
          renderState(data);
          showToast(data.ok ? 'Fetched & queued!' : (data.error || 'Fetch failed'));
        }
      } else if (act === 'del') {
        delete window._wishCandidates[wid];
        delete window._wishDrafts[wid];
        window._lastWishSig = '';
        const res = await hostFetch('/api/host/wishlist/' + encodeURIComponent(wid), { method: 'DELETE' });
        if (res.ok) renderState(await res.json());
      }
    });
    document.getElementById('moodSelect').onchange = (ev) => saveQuickSettings({ activePartyMoodId: ev.target.value }).catch(() => {});
    document.getElementById('genreSelect').onchange = (ev) => saveQuickSettings({ autoDjPreferredGenre: ev.target.value }).catch(() => {});
    document.getElementById('maxDurSelect').onchange = (ev) => saveQuickSettings({ maxTrackDurationMinutes: Number(ev.target.value) }).catch(() => {});
    document.getElementById('maxQueueSelect').onchange = (ev) => saveQuickSettings({ maxGuestQueueSize: Number(ev.target.value) }).catch(() => {});
    document.getElementById('skipThreshSelect').onchange = (ev) => saveQuickSettings({ voteToSkipThreshold: Number(ev.target.value) }).catch(() => {});

    document.getElementById('pendingUploadsList').addEventListener('click', async (ev) => {
      const btn = ev.target.closest('button[data-uact]');
      if (!btn) return;
      const uid = btn.dataset.uid;
      if (btn.dataset.uact === 'approve') {
        const res = await hostFetch('/api/host/uploads/' + encodeURIComponent(uid) + '/approve', { method: 'POST' });
        if (res.ok) { renderState(await res.json()); showToast('Approved & queued'); }
      } else {
        const res = await hostFetch('/api/host/uploads/' + encodeURIComponent(uid), { method: 'DELETE' });
        if (res.ok) { renderState(await res.json()); showToast('Upload rejected'); }
      }
    });

    async function downloadProtectedExport(url, filename) {
      const res = await hostFetch(url);
      if (!res.ok) { showToast('Export failed'); return; }
      const blob = await res.blob();
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = filename;
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    }
    document.getElementById('exportM3uBtn').onclick = () => downloadProtectedExport('/api/host/export.m3u', 'party-playlist.m3u').catch(() => {});
    document.getElementById('exportCsvBtn').onclick = () => downloadProtectedExport('/api/host/export.csv', 'party-history.csv').catch(() => {});
    document.getElementById('resetSessionBtn').onclick = async () => {
      if (!confirm('Start a new party session recap? (Full history stays in SQLite.)')) return;
      const res = await hostFetch('/api/host/session/reset', { method: 'POST' });
      if (res.ok) { renderState(await res.json()); showToast('New party session started'); }
    };

    function connectWs() {
      const proto = location.protocol === 'https:' ? 'wss://' : 'ws://';
      const ws = new WebSocket(proto + location.host + '/ws/guest');
      ws.onmessage = () => refreshHostState().catch(() => {});
      ws.onclose = () => setTimeout(connectWs, 2500);
    }

    if (hostToken) {
      setLoggedIn(true);
      refreshHostState().catch(() => {});
    } else {
      setLoggedIn(false);
    }
    connectWs();
  </script>
</body>
</html>''';
}
