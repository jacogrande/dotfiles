// Workspace Bookmarks — Arc-style pinned section at the top of Vivaldi's
// vertical tab bar, scoped to the active workspace.
//
// Storage: Other bookmarks / Workspaces / <workspace name>. Plain bookmarks,
// so they sync and show up in the Bookmarks panel too.
//
// Drag a tab onto the section to move it there (bookmark + close the tab), or
// drop a link to bookmark it. Click an item to
// focus its open tab or open it; middle-click opens in the background;
// double-click the title to rename; × removes. Drag items to reorder.
//
// Folders: + in the header makes one. Click a folder to collapse/expand it,
// middle-click to open everything in it. Drop onto the middle of a folder to
// put things inside; hovering a collapsed folder mid-drag springs it open.
// × on a folder ungroups it (contents move up a level); Shift+× deletes it all.
//
// Loaded from window.html (patched in by install.sh). Vivaldi's React app runs
// in main.html and renders into this document, so the DOM is ours to read but
// tab-drag bookkeeping lives over there — see patchDragEnd().
(() => {
  'use strict';
  if (window.__wsbmLoaded) return;
  window.__wsbmLoaded = true;

  const ROOT_TITLE = 'Workspaces';
  const NO_WS_TITLE = 'No Workspace';
  const REORDER_MIME = 'wsbm/bookmark-id';
  const STORE_KEY = 'wsbm.v1';

  let windowId = null;
  let workspaces = [];       // [{id, name}]
  let activeWs = null;       // {id, name} or null
  let folderId = null;
  let section = null;
  let renderSeq = 0;
  let nodeParent = new Map(); // bookmark id -> parent id, for everything rendered
  let draggingId = null;      // bookmark/folder being reordered
  let pendingRename = null;   // folder id to put into rename mode once rendered

  // ---------- persisted UI state ----------

  const store = (() => {
    let s = {};
    try { s = JSON.parse(localStorage.getItem(STORE_KEY)) || {}; } catch {}
    s.folders ??= {};        // workspace id -> bookmark folder id
    s.collapsed ??= {};      // workspace id -> bool
    s.folderCollapsed ??= {}; // bookmark folder id -> true
    return {
      get: () => s,
      save: () => { try { localStorage.setItem(STORE_KEY, JSON.stringify(s)); } catch {} },
    };
  })();

  // ---------- helpers ----------

  const pref = path => new Promise(res => vivaldi.prefs.get(path, v => res(v)));
  const prefValue = v => (v && !Array.isArray(v) && 'value' in v ? v.value : v);
  const wsKey = ws => (ws ? String(ws.id) : 'none');
  const favicon = url => `chrome://favicon/size/16@2x/${url}`;
  const FOLDER_SVG = '<svg viewBox="0 0 16 16" width="16" height="16"><path d="M1.75 4.25a1 1 0 0 1 1-1h3.4l1.5 1.6h5.6a1 1 0 0 1 1 1v6.4a1 1 0 0 1-1 1H2.75a1 1 0 0 1-1-1z" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/></svg>';
  const FOLDER_OPEN_SVG = '<svg viewBox="0 0 16 16" width="16" height="16"><path d="M1.75 12.25v-8a1 1 0 0 1 1-1h3.4l1.5 1.6h4.6a1 1 0 0 1 1 1v1.4M1.75 12.25l1.9-4.9a1 1 0 0 1 .93-.6h9.7a.6.6 0 0 1 .56.82l-1.7 4.3a.6.6 0 0 1-.56.38z" fill="none" stroke="currentColor" stroke-width="1.2" stroke-linejoin="round"/></svg>';

  function el(tag, cls, props = {}) {
    const n = document.createElement(tag);
    if (cls) n.className = cls;
    return Object.assign(n, props);
  }

  function tabWorkspaceId(tab) {
    try { return JSON.parse(tab.vivExtData || '{}').workspaceId; } catch { return undefined; }
  }

  // true if `id` is `ancestor` or sits somewhere below it
  function isWithin(id, ancestor) {
    for (let cur = id; cur !== undefined; cur = nodeParent.get(cur))
      if (cur === ancestor) return true;
    return false;
  }

  function bookmarksIn(nodes) {
    return nodes.flatMap(n => (n.url ? [n] : bookmarksIn(n.children || [])));
  }

  function sameUrl(a, b) {
    try {
      const x = new URL(a), y = new URL(b);
      return x.origin === y.origin && x.pathname.replace(/\/$/, '') === y.pathname.replace(/\/$/, '');
    } catch { return a === b; }
  }

  // ---------- workspace + folder resolution ----------

  async function loadWorkspaces() {
    const list = prefValue(await pref('vivaldi.workspaces.list')) || [];
    workspaces = list.map(w => ({ id: w.id, name: w.name }));
  }

  async function detectActiveWorkspace() {
    const [tab] = await chrome.tabs.query({ active: true, windowId });
    const id = tab && tabWorkspaceId(tab);
    activeWs = id === undefined ? null
      : workspaces.find(w => String(w.id) === String(id)) || null;
  }

  async function rootFolder() {
    const [tree] = await chrome.bookmarks.getTree();
    // children: Bookmarks (bar), Other bookmarks, Trash — Other is the parent
    const other = tree.children.find(c => c.id === '2') || tree.children[1] || tree.children[0];
    const kids = await chrome.bookmarks.getChildren(other.id);
    return kids.find(k => !k.url && k.title === ROOT_TITLE)
      || chrome.bookmarks.create({ parentId: other.id, title: ROOT_TITLE });
  }

  // Serialized so concurrent drops/renders can't create duplicate folders.
  let folderLock = Promise.resolve();
  function resolveFolder(ws, create) {
    const run = folderLock.then(() => resolveFolderNow(ws, create));
    folderLock = run.catch(() => {});
    return run;
  }

  async function resolveFolderNow(ws, create) {
    const s = store.get();
    const key = wsKey(ws);
    const title = ws ? ws.name : NO_WS_TITLE;
    const known = s.folders[key];
    if (known) {
      try {
        const [f] = await chrome.bookmarks.get(known);
        if (f && !f.url) {
          if (f.title !== title) await chrome.bookmarks.update(f.id, { title }); // workspace renamed
          return f.id;
        }
      } catch {} // folder was deleted
    }
    const root = await rootFolder();
    const kids = await chrome.bookmarks.getChildren(root.id);
    let f = kids.find(k => !k.url && k.title === title);
    if (!f && !create) return null;
    f ||= await chrome.bookmarks.create({ parentId: root.id, title });
    s.folders[key] = f.id;
    store.save();
    return f.id;
  }

  // ---------- actions ----------

  let addQueue = Promise.resolve();
  // target: {parentId, index} from dropTarget(); omitted = end of the workspace folder
  function addBookmarks(items, target) {
    addQueue = addQueue.then(() => addBookmarksNow(items, target)).catch(e => console.error('[wsbm]', e));
    return addQueue;
  }

  async function addBookmarksNow(items, target) {
    folderId = await resolveFolder(activeWs, true);
    const parentId = target?.parentId || folderId;
    let index = target?.index;
    const existing = await chrome.bookmarks.getChildren(parentId);
    for (const { url, title } of items) {
      if (!url) continue;
      if (existing.some(b => b.url && sameUrl(b.url, url))) continue;
      const props = { parentId, title: title || url, url };
      if (index !== undefined) props.index = index++;
      await chrome.bookmarks.create(props);
    }
    flash();
  }

  async function createFolder() {
    const parentId = await resolveFolder(activeWs, true);
    delete store.get().collapsed[wsKey(activeWs)];
    store.save();
    const f = await chrome.bookmarks.create({ parentId, title: 'New folder' });
    pendingRename = f.id;
    scheduleRender();
  }

  // Remove a folder but keep its contents, moved up into its slot.
  async function ungroupFolder(f) {
    const kids = await chrome.bookmarks.getChildren(f.id);
    for (const [i, k] of kids.entries())
      await chrome.bookmarks.move(k.id, { parentId: f.parentId, index: f.index + i });
    await chrome.bookmarks.remove(f.id);
  }

  async function openFolder(f) {
    const [tree] = await chrome.bookmarks.getSubTree(f.id);
    for (const bm of bookmarksIn(tree.children || [])) await openBookmark(bm, true);
  }

  // Dropping a tab moves it: bookmark it, then close the tab.
  async function moveTabsToBookmarks(tabIds, target) {
    const tabs = (await Promise.all(tabIds.map(id => chrome.tabs.get(id).catch(() => null)))).filter(Boolean);
    if (!tabs.length) return;
    await addBookmarks(tabs.map(t => ({ url: t.url, title: t.title })), target);
    // let Vivaldi finish reverting the drag before the tab disappears under it
    await new Promise(r => setTimeout(r, 250));
    const ws = String(activeWs?.id ?? '');
    const left = (await chrome.tabs.query({ windowId }))
      .filter(t => String(tabWorkspaceId(t) ?? '') === ws && !tabIds.includes(t.id));
    if (!left.length) {
      // closing the workspace's last tab would close the window / leave the workspace
      const props = { windowId, active: true };
      if (activeWs) props.workspaceId = activeWs.id;
      await chrome.tabs.create(props);
    }
    await chrome.tabs.remove(tabs.map(t => t.id));
  }

  async function openBookmark(bm, background) {
    const tabs = await chrome.tabs.query({ windowId });
    const ws = activeWs ? String(activeWs.id) : undefined;
    const open = tabs.find(t => sameUrl(t.url, bm.url) && String(tabWorkspaceId(t) ?? '') === String(ws ?? ''));
    if (open && !background) return chrome.tabs.update(open.id, { active: true });
    // Vivaldi's tabs.create takes workspaceId as a top-level property (it's what
    // its own UI passes). vivExtData on create/update is silently replaced, which
    // left the tab with no workspace and made Vivaldi jump to "No workspace".
    const props = { windowId, url: bm.url, active: !background };
    if (activeWs) props.workspaceId = activeWs.id;
    return chrome.tabs.create(props);
  }

  // ---------- tab drag plumbing ----------

  // A tab dragged out of the strip becomes a native drag. When it ends over
  // this window, Vivaldi's onDragEnd handler tears the tab off into a new
  // window unless one of its own drop targets claimed it (a private flag we
  // can't reach). So we wrap onDragEnd listeners in main.html: if our section
  // just took the drop, report the drag as cancelled and the tab snaps back.
  function patchDragEnd() {
    const main = chrome.extension.getViews().find(v => v.location.pathname.endsWith('/main.html'));
    if (!main || main.__wsbmPatched) return;
    const ev = main.vivaldi.tabsPrivate.onDragEnd;
    const add = ev.addListener.bind(ev);
    const remove = ev.removeListener.bind(ev);
    const has = ev.hasListener.bind(ev);
    const wrappers = new WeakMap();
    ev.addListener = fn => {
      const w = (cancelled, ...rest) => {
        // give our drop handler (separate IPC) a moment to land first
        setTimeout(() => {
          const claimed = Date.now() - (main.__wsbmDropAt || 0) < 1500;
          fn(cancelled || claimed, ...rest);
        }, 60);
      };
      wrappers.set(fn, w);
      add(w);
    };
    ev.removeListener = fn => remove(wrappers.get(fn) || fn);
    ev.hasListener = fn => has(wrappers.get(fn) || fn);
    main.__wsbmPatched = true;
  }

  function claimNativeDrop() {
    const main = chrome.extension.getViews().find(v => v.location.pathname.endsWith('/main.html'));
    if (main) main.__wsbmDropAt = Date.now();
  }

  // Short drags stay "internal" (mouse events, no native drag) until the tab
  // is pulled ~80px past the strip, so a drop right above the first tab
  // arrives as a plain mouseup. Track tab mousedowns to cover that case.
  let pendingTabDrag = null; // {id, x, y, moved}

  function onWindowMouseDown(e) {
    if (e.button !== 0) return;
    const w = e.target.closest?.('.tab-strip .tab-wrapper[data-id^="tab-"]');
    pendingTabDrag = w ? { id: +w.dataset.id.slice(4), x: e.clientX, y: e.clientY, moved: false } : null;
  }

  function onWindowMouseMove(e) {
    if (!pendingTabDrag || !section) return;
    if (!pendingTabDrag.moved && Math.hypot(e.clientX - pendingTabDrag.x, e.clientY - pendingTabDrag.y) > 5)
      pendingTabDrag.moved = true;
    if (!pendingTabDrag.moved) return;
    const over = section.contains(e.target);
    section.classList.toggle('wsbm-over', over);
    if (over) markTarget(dropTarget(e)); else clearMarks();
  }

  function onWindowMouseUp(e) {
    const d = pendingTabDrag;
    pendingTabDrag = null;
    if (!section) return;
    section.classList.remove('wsbm-over');
    const target = d?.moved && section.contains(e.target) ? dropTarget(e) : null;
    clearMarks();
    if (target) moveTabsToBookmarks([d.id], target);
  }

  function dragKind(dt) {
    const types = [...dt.types];
    if (types.includes(REORDER_MIME)) return 'reorder';
    if (types.includes('text/uri-list') || types.some(t => /tab/i.test(t))) return 'add';
    return null;
  }

  function onDragOver(e) {
    const kind = dragKind(e.dataTransfer);
    if (!kind) return;
    e.preventDefault();
    e.stopPropagation();
    section.classList.add('wsbm-over');
    const target = dropTarget(e);
    const ok = kind === 'add' || canMoveTo(draggingId, target);
    e.dataTransfer.dropEffect = !ok ? 'none' : kind === 'reorder' ? 'move' : 'copy';
    markTarget(ok ? target : null);
    springOpen(ok ? target : null);
  }

  function onDragLeave(e) {
    if (!section.contains(e.relatedTarget)) {
      section.classList.remove('wsbm-over');
      clearMarks();
      springOpen(null);
    }
  }

  async function onDrop(e) {
    const dt = e.dataTransfer;
    const kind = dragKind(dt);
    if (!kind) return;
    e.preventDefault();
    e.stopPropagation();
    section.classList.remove('wsbm-over');
    const target = dropTarget(e);
    clearMarks();
    springOpen(null);

    if (kind === 'reorder') {
      const id = dt.getData(REORDER_MIME);
      draggingId = null;
      if (!canMoveTo(id, target)) return;
      // index counts the moved item in its old slot; Chrome adjusts for that
      const props = { parentId: target.parentId || folderId };
      if (target.index !== undefined) props.index = target.index;
      return chrome.bookmarks.move(id, props);
    }

    claimNativeDrop();
    // Vivaldi tab drags carry {ids:[...]} JSON under a custom type
    for (const t of dt.types) {
      if (t.startsWith('text/') || t === 'Files') continue;
      try {
        const data = JSON.parse(dt.getData(t));
        if (Array.isArray(data?.ids) && data.ids.length) return moveTabsToBookmarks(data.ids, target);
      } catch {}
    }
    const url = (dt.getData('text/uri-list') || '').split(/\r?\n/).find(l => l && !l.startsWith('#'))
      || dt.getData('text/plain');
    if (!url) return;
    const tabs = await chrome.tabs.query({ windowId });
    const tab = tabs.find(t => t.url === url);
    // a tab-strip drag without readable ids: still move the tab it came from
    const fromTabStrip = dt.types.some(t => !t.startsWith('text/') && t !== 'Files') || !dt.types.includes('text/html');
    if (tab && fromTabStrip) return moveTabsToBookmarks([tab.id], target);
    const html = dt.getData('text/html');
    const linkText = html && new DOMParser().parseFromString(html, 'text/html').body.textContent.trim();
    addBookmarks([{ url, title: tab?.title || linkText || url }], target);
  }

  // ---------- drop targets ----------

  // Where a drop at the pointer lands: {parentId, index, row, mode}. Rows are
  // a flat list (folders' children follow them, indented), so walk them top
  // down. Folders split into thirds: before / into / after; an open folder's
  // bottom third is "into, first" since its children are drawn right below.
  // index undefined = append.
  function dropTarget(e) {
    for (const row of section.querySelectorAll('.wsbm-row')) {
      const r = row.getBoundingClientRect();
      if (e.clientY >= r.bottom) continue;
      const y = (e.clientY - r.top) / r.height;
      const { parent: parentId, id } = row.dataset;
      const index = +row.dataset.index;
      if (row.classList.contains('wsbm-placeholder')) return { parentId, index: 0, row, mode: 'into' };
      if (!row.classList.contains('wsbm-folder'))
        return y < .5 ? { parentId, index, row, mode: 'before' } : { parentId, index: index + 1, row, mode: 'after' };
      const open = row.classList.contains('wsbm-open');
      if (y < .25) return { parentId, index, row, mode: 'before' };
      if (y > .75 && !open) return { parentId, index: index + 1, row, mode: 'after' };
      return { parentId: id, index: open ? 0 : undefined, row, mode: 'into' };
    }
    return { parentId: folderId, index: undefined, row: null, mode: 'end' };
  }

  // a folder can't go inside itself
  function canMoveTo(id, target) {
    return !id || !target.parentId || !isWithin(target.parentId, id);
  }

  function markTarget(t) {
    clearMarks();
    if (!t) return;
    if (t.mode === 'end') section.classList.add('wsbm-insert-end');
    else t.row.classList.add(`wsbm-insert-${t.mode}`);
  }

  function clearMarks() {
    section?.classList.remove('wsbm-insert-end');
    section?.querySelectorAll('.wsbm-insert-before, .wsbm-insert-after, .wsbm-insert-into')
      .forEach(n => n.classList.remove('wsbm-insert-before', 'wsbm-insert-after', 'wsbm-insert-into', 'wsbm-insert-end'));
  }

  // hovering a closed folder mid-drag opens it
  let springTimer = 0, springId = null;
  function springOpen(t) {
    const row = t?.mode === 'into' ? t.row : null;
    const id = row?.classList.contains('wsbm-folder') && !row.classList.contains('wsbm-open') ? row.dataset.id : null;
    if (id === springId) return;
    clearTimeout(springTimer);
    springId = id;
    if (id) springTimer = setTimeout(() => {
      springId = null;
      setFolderOpen(id, true);
    }, 650);
  }

  function setFolderOpen(id, open) {
    const c = store.get().folderCollapsed;
    if (open) delete c[id]; else c[id] = true;
    store.save();
    render();
  }

  // ---------- rendering ----------

  function flash() {
    section?.classList.add('wsbm-flash');
    setTimeout(() => section?.classList.remove('wsbm-flash'), 450);
  }

  function buildSection() {
    const s = el('section', 'wsbm');
    s.id = 'wsbm';
    const header = el('div', 'wsbm-header');
    const toggle = el('button', 'wsbm-toggle', { type: 'button', tabIndex: -1 });
    toggle.append(el('span', 'wsbm-chevron'), el('span', 'wsbm-name'));
    toggle.addEventListener('click', () => {
      const c = store.get().collapsed;
      c[wsKey(activeWs)] = !c[wsKey(activeWs)];
      store.save();
      render();
    });
    const add = el('button', 'wsbm-newfolder', { type: 'button', tabIndex: -1, title: 'New folder', textContent: '+' });
    add.addEventListener('click', () => createFolder().catch(e => console.error('[wsbm]', e)));
    header.append(toggle, el('span', 'wsbm-count'), add);
    s.append(header, el('div', 'wsbm-list'), el('div', 'wsbm-hint', { textContent: 'Drop a tab here to bookmark it' }));
    s.addEventListener('dragover', onDragOver);
    s.addEventListener('dragleave', onDragLeave);
    s.addEventListener('drop', onDrop);
    return s;
  }

  // Shared by bookmark and folder rows: rename, remove button, drag source.
  function buildRow(node, depth, cls, onRemove) {
    const row = el('div', `wsbm-row ${cls}`, { draggable: true });
    Object.assign(row.dataset, { id: node.id, parent: node.parentId, index: node.index });
    row.style.setProperty('--depth', depth);
    const title = el('span', 'wsbm-title', { textContent: node.title || node.url || '' });
    const del = el('button', 'wsbm-remove', { type: 'button', tabIndex: -1, textContent: '×' });
    row.append(title, del);

    del.addEventListener('click', e => { e.stopPropagation(); onRemove(e); });
    row.startRename = () => {
      title.contentEditable = 'plaintext-only';
      title.focus();
      document.getSelection().selectAllChildren(title);
    };
    title.addEventListener('dblclick', e => { e.stopPropagation(); row.startRename(); });
    const commit = save => {
      if (!title.isContentEditable) return;
      title.contentEditable = 'false';
      const t = title.textContent.trim();
      if (save && t && t !== node.title) chrome.bookmarks.update(node.id, { title: t });
      else title.textContent = node.title || node.url || '';
    };
    title.addEventListener('keydown', e => {
      e.stopPropagation();
      if (e.key === 'Enter') { e.preventDefault(); commit(true); }
      if (e.key === 'Escape') commit(false);
    });
    title.addEventListener('blur', () => commit(true));
    row.addEventListener('dragstart', e => {
      draggingId = node.id;
      e.dataTransfer.setData(REORDER_MIME, node.id);
      if (node.url) e.dataTransfer.setData('text/uri-list', node.url);
      e.dataTransfer.effectAllowed = 'copyMove';
    });
    row.addEventListener('dragend', () => { draggingId = null; });
    return { row, title, del };
  }

  function buildItem(bm, depth) {
    const { row, title, del } = buildRow(bm, depth, 'wsbm-item', () => chrome.bookmarks.remove(bm.id));
    row.title = `${bm.title}\n${bm.url}`;
    del.title = 'Remove bookmark';
    row.prepend(el('img', 'wsbm-fav', { src: favicon(bm.url), width: 16, height: 16, draggable: false }));
    row.addEventListener('click', e => {
      if (e.target === del || title.isContentEditable) return;
      openBookmark(bm, e.ctrlKey || e.metaKey);
    });
    row.addEventListener('auxclick', e => {
      if (e.button === 1) { e.preventDefault(); openBookmark(bm, true); }
    });
    return row;
  }

  function buildFolder(f, depth, open) {
    const { row, title, del } = buildRow(f, depth, `wsbm-folder${open ? ' wsbm-open' : ''}`,
      e => (e.shiftKey ? chrome.bookmarks.removeTree(f.id) : ungroupFolder(f)));
    const n = bookmarksIn(f.children || []).length;
    row.title = f.title;
    del.title = 'Remove folder, keep its bookmarks (Shift-click: delete everything in it)';
    row.prepend(el('span', 'wsbm-folder-icon', { innerHTML: open ? FOLDER_OPEN_SVG : FOLDER_SVG }));
    del.before(el('span', 'wsbm-folder-count', { textContent: n ? String(n) : '' }));
    // toggle on a short delay so a double-click can rename instead
    let toggleTimer = 0;
    row.addEventListener('click', e => {
      if (e.target === del || title.isContentEditable) return;
      clearTimeout(toggleTimer);
      if (e.detail <= 1) toggleTimer = setTimeout(() => setFolderOpen(f.id, !open), 200);
    });
    title.addEventListener('dblclick', () => clearTimeout(toggleTimer));
    row.addEventListener('auxclick', e => {
      if (e.button === 1) { e.preventDefault(); openFolder(f); }
    });
    return row;
  }

  function buildRows(nodes, depth, out = []) {
    for (const n of nodes) {
      nodeParent.set(n.id, n.parentId);
      if (n.url) { out.push(buildItem(n, depth)); continue; }
      const open = !store.get().folderCollapsed[n.id];
      out.push(buildFolder(n, depth, open));
      if (!open) continue;
      if (n.children?.length) buildRows(n.children, depth + 1, out);
      else {
        const p = el('div', 'wsbm-row wsbm-placeholder', { textContent: 'Empty' });
        Object.assign(p.dataset, { parent: n.id, index: 0 });
        p.style.setProperty('--depth', depth + 1);
        out.push(p);
      }
    }
    return out;
  }

  async function render() {
    if (!section || windowId === null) return;
    const seq = ++renderSeq;
    folderId = await resolveFolder(activeWs, false);
    const nodes = folderId ? (await chrome.bookmarks.getSubTree(folderId))[0].children || [] : [];
    if (seq !== renderSeq) return; // a newer render started meanwhile

    const count = bookmarksIn(nodes).length;
    const collapsed = !!store.get().collapsed[wsKey(activeWs)];
    section.classList.toggle('wsbm-collapsed', collapsed);
    section.classList.toggle('wsbm-empty', nodes.length === 0);
    section.querySelector('.wsbm-name').textContent = activeWs ? activeWs.name : 'Bookmarks';
    section.querySelector('.wsbm-count').textContent = count ? String(count) : '';
    nodeParent = new Map();
    section.querySelector('.wsbm-list').replaceChildren(...buildRows(nodes, 0));

    const renaming = pendingRename && section.querySelector(`.wsbm-row[data-id="${pendingRename}"]`);
    if (renaming) { pendingRename = null; renaming.startRename(); }
  }

  let renderTimer = 0;
  function scheduleRender() {
    clearTimeout(renderTimer);
    renderTimer = setTimeout(render, 30);
  }

  // ---------- mounting ----------

  function mount() {
    const container = document.querySelector('#tabs-tabbar-container #tabs-container');
    const strip = container?.querySelector(':scope > .resize');
    const vertical = container?.getAttribute('aria-orientation') === 'vertical';
    if (!strip || !vertical) {
      if (section && !vertical) { section.remove(); }
      return;
    }
    if (section?.parentNode === container && section.nextElementSibling === strip) return;
    section ||= buildSection();
    container.insertBefore(section, strip);
    render();
  }

  function injectStyle() {
    const style = el('style', '', { id: 'wsbm-style' });
    style.textContent = `
      /* contain: inline-size keeps long titles from widening the whole tab bar
         (Vivaldi sizes tabs from #tabs-container's width) */
      #wsbm { position: relative; display: flex; flex-direction: column; flex: 0 0 auto; min-width: 0; contain: inline-size;
        margin: 4px 6px 6px; padding: 4px; border-radius: calc(var(--radius, 8px) + 4px);
        background: color-mix(in srgb, var(--colorBgIntense, #fff) 55%, transparent);
        box-shadow: 0 1px 0 color-mix(in srgb, var(--colorFg) 6%, transparent);
        transition: background .15s, box-shadow .15s, outline-color .15s;
        outline: 2px dashed transparent; outline-offset: -2px; }
      #wsbm.wsbm-over { outline-color: var(--colorHighlightBg);
        background: color-mix(in srgb, var(--colorHighlightBg) 14%, var(--colorBgIntense)); }
      #wsbm.wsbm-flash { box-shadow: 0 0 0 2px color-mix(in srgb, var(--colorHighlightBg) 60%, transparent); }
      #wsbm .wsbm-header { display: flex; align-items: center; gap: 4px; padding: 0 4px; height: 24px; }
      #wsbm .wsbm-toggle { all: unset; display: flex; align-items: center; gap: 6px; flex: 1; min-width: 0;
        font-size: 11px; font-weight: 600; letter-spacing: .04em; text-transform: uppercase;
        color: var(--colorFgFaded); cursor: default; }
      #wsbm .wsbm-name { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
      #wsbm .wsbm-chevron { width: 0; height: 0; border: 4px solid transparent; border-left: 5px solid currentColor;
        border-right-width: 0; transform: rotate(90deg); transition: transform .15s; }
      #wsbm.wsbm-collapsed .wsbm-chevron { transform: none; }
      #wsbm .wsbm-count { font-size: 11px; color: var(--colorFgFaded); opacity: .7; }
      #wsbm .wsbm-newfolder { all: unset; width: 18px; height: 18px; line-height: 17px; text-align: center;
        border-radius: 5px; font-size: 15px; color: var(--colorFgFaded); opacity: 0; transition: opacity .15s; }
      #wsbm .wsbm-header:hover .wsbm-newfolder { opacity: 1; }
      #wsbm .wsbm-newfolder:hover { background: color-mix(in srgb, var(--colorFg) 12%, transparent); }
      #wsbm .wsbm-list { display: flex; flex-direction: column; gap: 1px; max-height: 40vh; overflow-y: auto; }
      #wsbm.wsbm-collapsed .wsbm-list { display: none; }
      #wsbm .wsbm-row { display: flex; align-items: center; gap: 8px; height: 30px; flex: none;
        padding: 0 6px 0 calc(8px + var(--depth, 0) * 16px);
        border-radius: var(--radius, 8px); color: inherit; cursor: default; position: relative; }
      #wsbm .wsbm-row:not(.wsbm-placeholder):hover { background: color-mix(in srgb, var(--colorFg) 8%, transparent); }
      #wsbm .wsbm-fav { flex: 0 0 16px; border-radius: 3px; }
      #wsbm .wsbm-folder-icon { flex: 0 0 16px; height: 16px; color: var(--colorFgFaded); }
      #wsbm .wsbm-folder-icon svg { display: block; }
      #wsbm .wsbm-folder .wsbm-title { font-weight: 500; }
      #wsbm .wsbm-folder-count { font-size: 11px; color: var(--colorFgFaded); opacity: .7; }
      #wsbm .wsbm-folder:hover .wsbm-folder-count { display: none; }
      #wsbm .wsbm-placeholder { height: 24px; padding-left: calc(32px + (var(--depth, 1) - 1) * 16px);
        font-size: 11px; font-style: italic; color: var(--colorFgFaded); opacity: .7; }
      #wsbm .wsbm-insert-into { background: color-mix(in srgb, var(--colorHighlightBg) 22%, transparent) !important;
        box-shadow: inset 0 0 0 1.5px var(--colorHighlightBg); }
      #wsbm.wsbm-insert-end::after { content: ''; position: absolute; left: 10px; right: 10px; bottom: 2px;
        height: 2px; border-radius: 1px; background: var(--colorHighlightBg); }
      #wsbm .wsbm-title { flex: 1; min-width: 0; font-size: 12px; overflow: hidden; text-overflow: ellipsis;
        white-space: nowrap; outline: none; }
      #wsbm .wsbm-title[contenteditable="plaintext-only"] { text-overflow: clip; background: var(--colorBgIntense);
        box-shadow: 0 0 0 2px var(--colorHighlightBg); border-radius: 4px; padding: 0 3px; }
      #wsbm .wsbm-remove { all: unset; width: 18px; height: 18px; line-height: 17px; text-align: center;
        border-radius: 5px; font-size: 15px; color: var(--colorFgFaded); opacity: 0; }
      #wsbm .wsbm-row:hover .wsbm-remove { opacity: 1; }
      #wsbm .wsbm-remove:hover { background: color-mix(in srgb, var(--colorFg) 12%, transparent); }
      #wsbm .wsbm-insert-before::before, #wsbm .wsbm-insert-after::after { content: ''; position: absolute;
        left: calc(6px + var(--depth, 0) * 16px); right: 6px; height: 2px; border-radius: 1px; background: var(--colorHighlightBg); }
      #wsbm .wsbm-insert-before::before { top: -1px; }
      #wsbm .wsbm-insert-after::after { bottom: -1px; }
      #wsbm .wsbm-hint { display: none; padding: 6px 8px 8px; font-size: 12px; color: var(--colorFgFaded); }
      #wsbm.wsbm-empty:not(.wsbm-collapsed) .wsbm-hint { display: block; }
    `;
    document.head.append(style);
  }

  // ---------- boot ----------

  async function refreshWorkspace() {
    if (windowId === null) return;
    await detectActiveWorkspace();
    scheduleRender();
  }

  async function init() {
    injectStyle();
    windowId = (await chrome.windows.getCurrent()).id;
    await loadWorkspaces();
    await detectActiveWorkspace();
    patchDragEnd();

    new MutationObserver(mount).observe(document.body, { childList: true, subtree: true });
    mount();

    chrome.tabs.onActivated.addListener(i => i.windowId === windowId && refreshWorkspace());
    chrome.tabs.onUpdated.addListener((id, info, tab) => tab.windowId === windowId && tab.active && 'vivExtData' in info && refreshWorkspace());
    vivaldi.prefs.onChanged.addListener(c => {
      if (c.path === 'vivaldi.workspaces.list') loadWorkspaces().then(refreshWorkspace);
    });
    for (const ev of ['onCreated', 'onRemoved', 'onChanged', 'onMoved', 'onChildrenReordered'])
      chrome.bookmarks[ev].addListener(scheduleRender);

    window.addEventListener('mousedown', onWindowMouseDown, true);
    window.addEventListener('mousemove', onWindowMouseMove, true);
    window.addEventListener('mouseup', onWindowMouseUp, true);
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init);
  else init();
})();
