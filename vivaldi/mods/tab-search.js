// Tab to Search — Chrome-style keyword search in Vivaldi's address bar.
//
// Type the start of a site ("you", "git", "red"…) and a "Tab — Search YouTube"
// hint appears. Press Tab to switch to that site's search: the field shows a
// "YouTube" chip, and whatever you type next searches YouTube. Backspace on
// an empty query leaves the mode. Esc works as usual.
//
// Sites come from Vivaldi's own search engines (Settings → Search), matched by
// name, domain or nickname, so adding an engine there makes it Tab-searchable.
// Under the hood Tab just rewrites the field to "<nickname> " — Vivaldi's
// native nickname search — and the chip hides the nickname, so Enter, the
// suggestion dropdown and history all behave natively.
//
// On first run it adds a few common engines (SEED below) that aren't there yet.
// Delete any in Settings and they stay deleted.
//
// Loaded from window.html (patched in by install.sh).
(() => {
  'use strict';
  if (window.__tabSearchLoaded) return;
  window.__tabSearchLoaded = true;

  const SEED_KEY = 'tabsearch.seeded.v1';
  const SEED = [
    { name: 'YouTube', keyword: 'yt', url: 'https://www.youtube.com/results?search_query=%s',
      suggestUrl: 'https://suggestqueries.google.com/complete/search?client=firefox&ds=yt&q=%s' },
    { name: 'GitHub', keyword: 'gh', url: 'https://github.com/search?q=%s&type=repositories' },
    { name: 'Reddit', keyword: 'r', url: 'https://www.reddit.com/search/?q=%s' },
    { name: 'Amazon', keyword: 'am', url: 'https://www.amazon.com/s?k=%s' },
    { name: 'Google Maps', keyword: 'm', url: 'https://www.google.com/maps/search/%s' },
    { name: 'Wikipedia', keyword: 'w', url: 'https://en.wikipedia.org/wiki/Special:Search?search=%s' },
    { name: 'Arch Wiki', keyword: 'aw', url: 'https://wiki.archlinux.org/index.php?search=%s' },
    { name: 'AUR', keyword: 'aur', url: 'https://aur.archlinux.org/packages?K=%s' },
    { name: 'MDN', keyword: 'mdn', url: 'https://developer.mozilla.org/en-US/search?q=%s' },
    { name: 'npm', keyword: 'npm', url: 'https://www.npmjs.com/search?q=%s' },
  ];

  const INPUT_SEL = '#urlFieldInput';
  const MIN_TYPED = 2;
  const STARTER_PACK_KEYWORD = /^@/; // @bookmarks, @history, @tabs

  let engines = []; // [{name, keyword, host, favicon, nameLc, words}]
  let hintEngine = null; // engine offered by the hint
  let lastTyped = '';    // text typed before Tab, restored by Backspace

  // ---------- engines ----------

  const hostOf = url => {
    try { return new URL(url.replace(/%s/g, 'x')).hostname.replace(/^www\d?\./, ''); }
    catch { return ''; }
  };

  async function loadEngines() {
    let res;
    try { res = await vivaldi.searchEngines.getTemplateUrls(); } catch (e) {
      console.warn('[tab-search] getTemplateUrls failed', e);
      return;
    }
    engines = (res.templateUrls || [])
      .filter(t => t.keyword && !STARTER_PACK_KEYWORD.test(t.keyword) && !t.starterPackId && t.url)
      .filter(t => t.isActive !== 2) // 2 = explicitly deactivated
      .map(t => {
        const host = hostOf(t.url);
        const nameLc = t.name.toLowerCase();
        return {
          name: t.name,
          keyword: t.keyword,
          host,
          // registrable label: "amazon" from amazon.com, "archlinux" from wiki.archlinux.org
          domain: host.split('.').slice(-2, -1)[0] || host,
          nameLc,
          nameFlat: nameLc.replace(/\s+/g, ''),
          words: nameLc.split(/\s+/),
          favicon: t.faviconUrl || (host ? `chrome://favicon/size/16@2x/https://${host}/` : ''),
        };
      });
  }

  async function seedEngines() {
    // localStorage is null in window.html; chrome.storage.local persists per profile
    const seeded = await new Promise(res => chrome.storage.local.get(SEED_KEY, v => res(v?.[SEED_KEY])));
    if (seeded) return;
    await loadEngines();
    const haveKw = new Set(engines.map(e => e.keyword));
    const haveHost = new Set(engines.map(e => e.host));
    for (const s of SEED) {
      if (haveKw.has(s.keyword) || haveHost.has(hostOf(s.url))) continue;
      try {
        await vivaldi.searchEngines.addTemplateUrl({
          guid: '', extensionId: '', readOnly: false,
          name: s.name, keyword: s.keyword, url: s.url,
          faviconUrl: `${new URL(s.url).origin}/favicon.ico`,
          postParams: '', suggestUrl: s.suggestUrl || '', suggestPostParams: '',
          imageUrl: '', imagePostParams: '', prepopulateId: 0, starterPackId: 0, isActive: 0,
        });
      } catch (e) { console.warn('[tab-search] could not add', s.name, e); }
    }
    chrome.storage.local.set({ [SEED_KEY]: 1 });
  }

  // ---------- matching ----------
  //
  // Each engine is matched against a few targets: its flattened name
  // ("googlemaps"), each name word ("maps"), its domain label ("amazon" from
  // amazon.com) and its nickname. Tiers, best first:
  //   nickname typed exactly            "yt"      → YouTube
  //   prefix of a target                "ama"     → Amazon
  //   prefix with typos (edit distance) "amzon", "yotub", "githbu"
  //   in-order letters (subsequence)    "amzn", "ytb", "rddt"
  // Fuzzy tiers need ≥3 chars and the same first letter, so ordinary words
  // and URLs rarely trigger a hint.

  // Optimal-string-alignment distance from q to the closest prefix of t.
  function prefixDistance(q, t) {
    const n = q.length, m = t.length;
    let prev2 = null, prev = Array.from({ length: m + 1 }, (_, j) => j);
    for (let i = 1; i <= n; i++) {
      const cur = [i];
      for (let j = 1; j <= m; j++) {
        const cost = q[i - 1] === t[j - 1] ? 0 : 1;
        let v = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost);
        if (prev2 && i > 1 && j > 1 && q[i - 1] === t[j - 2] && q[i - 2] === t[j - 1])
          v = Math.min(v, prev2[j - 2] + 1);
        cur.push(v);
      }
      prev2 = prev; prev = cur;
    }
    return Math.min(...prev.slice(1)); // best over every prefix t[0..j]
  }

  const isSubsequence = (q, t) => {
    let i = 0;
    for (const c of t) if (c === q[i]) i++;
    return i === q.length;
  };

  const maxTypos = len => (len <= 3 ? 0 : len <= 5 ? 1 : 2);

  function scoreTarget(q, t) {
    if (!t) return 0;
    if (t.startsWith(q)) return 90;
    if (q.length < 3 || q[0] !== t[0]) return 0;
    const d = prefixDistance(q, t);
    if (d <= maxTypos(q.length)) return 70 - 10 * d;
    if (isSubsequence(q, t)) return 40;
    return 0;
  }

  function scoreEngine(q, e) {
    if (e.keyword.toLowerCase() === q) return 100;
    let s = scoreTarget(q, e.nameFlat);
    // a word inside the name ("maps" in Google Maps) ranks a notch below,
    // the domain below that ("arch" → Arch Wiki rather than AUR on aur.archlinux.org)
    for (const w of e.words) s = Math.max(s, scoreTarget(q, w) - 5);
    for (const d of [e.domain, e.host]) s = Math.max(s, scoreTarget(q, d) - 8);
    return s;
  }

  // Best engine for what the user has typed, or null.
  function match(typed) {
    const q = typed.trim().toLowerCase();
    if (q.length < MIN_TYPED || /\s/.test(q)) return null;
    let best = null, bestScore = 0;
    for (const e of engines) {
      const score = scoreEngine(q, e);
      if (score > bestScore || (score && score === bestScore && e.name.length < best.name.length)) {
        best = e; bestScore = score;
      }
    }
    return best;
  }

  // Engine whose "<keyword> " prefixes the value, i.e. keyword mode is active.
  function activeEngine(value) {
    const sp = value.indexOf(' ');
    if (sp < 1) return null;
    const kw = value.slice(0, sp);
    return engines.find(e => e.keyword === kw) || null;
  }

  // ---------- input plumbing ----------

  const valueSetter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
  function setValue(input, v) {
    valueSetter.call(input, v);
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.setSelectionRange(v.length, v.length);
  }

  // The part the user actually typed (Vivaldi inline-autocompletes the rest as a selection).
  function typedText(input) {
    const { value, selectionStart, selectionEnd } = input;
    if (selectionEnd === value.length && selectionStart < selectionEnd) return value.slice(0, selectionStart);
    return value;
  }

  // ---------- overlay UI ----------

  const style = document.createElement('style');
  style.textContent = `
    .tabsearch-hint, .tabsearch-chip {
      position: fixed; z-index: 2147483000; pointer-events: none;
      display: none; align-items: center; gap: 6px;
      height: 20px; padding: 0 9px; border-radius: 999px;
      font: 500 12px/1 var(--fontFamily, system-ui), sans-serif;
      white-space: nowrap; box-sizing: border-box;
    }
    .tabsearch-hint {
      color: var(--colorFgFaded, #6b7280);
      background: var(--colorBgAlphaHeavy, rgba(127,127,127,.12));
    }
    .tabsearch-hint kbd {
      font: 600 10.5px/1 var(--fontFamily, system-ui), sans-serif;
      padding: 2px 5px; border-radius: 5px;
      color: var(--colorFg, #1f2937);
      background: var(--colorBg, #fff);
      box-shadow: 0 1px 0 rgba(0,0,0,.15);
    }
    .tabsearch-chip {
      color: var(--colorHighlightFg, #fff);
      background: var(--colorHighlightBg, #4a7dff);
      box-shadow: 0 1px 3px rgba(0,0,0,.18);
    }
    .tabsearch-chip img { width: 14px; height: 14px; border-radius: 3px; }
    .tabsearch-chip img[src=""] { display: none; }
  `;
  const hint = document.createElement('div');
  hint.className = 'tabsearch-hint';
  const chip = document.createElement('div');
  chip.className = 'tabsearch-chip';
  chip.innerHTML = '<img alt=""><span></span>';

  const measureCtx = document.createElement('canvas').getContext('2d');
  const textWidth = (input, text) => {
    const cs = getComputedStyle(input);
    measureCtx.font = `${cs.fontStyle} ${cs.fontWeight} ${cs.fontSize} ${cs.fontFamily}`;
    return measureCtx.measureText(text).width;
  };

  let styledInput = null;
  function clearInputStyle() {
    if (!styledInput) return;
    styledInput.style.removeProperty('padding-left');
    styledInput.style.removeProperty('text-indent');
    styledInput = null;
  }

  function render() {
    const input = document.activeElement?.matches?.(INPUT_SEL) ? document.activeElement : null;
    const active = input && activeEngine(input.value);
    hintEngine = input && !active ? match(typedText(input)) : null;

    if (!input) { hint.style.display = chip.style.display = 'none'; clearInputStyle(); return; }
    const r = input.getBoundingClientRect();
    const cs = getComputedStyle(input);

    // keyword mode: chip at the text start, "<kw> " hidden under it via negative indent
    if (active) {
      chip.querySelector('img').src = active.favicon;
      chip.querySelector('span').textContent = active.name;
      chip.style.display = 'flex';
      if (styledInput !== input) { clearInputStyle(); styledInput = input; }
      input.style.removeProperty('padding-left');
      const basePad = parseFloat(getComputedStyle(input).paddingLeft) || 0;
      const chipW = chip.getBoundingClientRect().width;
      input.style.setProperty('padding-left', `${basePad + chipW + 6}px`, 'important');
      input.style.setProperty('text-indent', `${-textWidth(input, active.keyword + ' ')}px`, 'important');
      chip.style.left = `${r.left + basePad}px`;
      chip.style.top = `${r.top + (r.height - 20) / 2}px`;
    } else {
      chip.style.display = 'none';
      clearInputStyle();
    }

    if (hintEngine) {
      hint.innerHTML = '<kbd>Tab</kbd><span></span>';
      hint.querySelector('span').textContent = `Search ${hintEngine.name}`;
      hint.style.display = 'flex';
      const hw = hint.getBoundingClientRect().width;
      hint.style.left = `${r.right - parseFloat(cs.paddingRight || 0) - hw - 6}px`;
      hint.style.top = `${r.top + (r.height - 20) / 2}px`;
    } else {
      hint.style.display = 'none';
    }
  }

  // ---------- events ----------

  function onKeyDown(ev) {
    const input = ev.target;
    if (!input?.matches?.(INPUT_SEL) || ev.isComposing) return;
    const mods = ev.ctrlKey || ev.altKey || ev.metaKey;

    if (ev.key === 'Tab' && !mods && !ev.shiftKey && hintEngine) {
      ev.preventDefault();
      ev.stopImmediatePropagation();
      lastTyped = typedText(input);
      setValue(input, `${hintEngine.keyword} `);
      hintEngine = null;
      render();
      return;
    }

    if (ev.key === 'Backspace' && !mods) {
      const active = activeEngine(input.value);
      if (active && input.value === `${active.keyword} ` &&
          input.selectionStart === input.value.length && input.selectionEnd === input.value.length) {
        ev.preventDefault();
        ev.stopImmediatePropagation();
        setValue(input, lastTyped);
        lastTyped = '';
        render();
      }
    }
  }

  window.__tabSearch = { match: t => match(t)?.name ?? null }; // for debugging from DevTools

  function start() {
    document.head.append(style);
    document.body.append(hint, chip);
    document.addEventListener('keydown', onKeyDown, true);
    // run after Vivaldi's handlers so we see the post-autocomplete value
    const later = () => requestAnimationFrame(render);
    for (const t of ['input', 'focusin', 'focusout', 'keyup', 'selectionchange'])
      document.addEventListener(t, later, true);
    window.addEventListener('resize', later);
    vivaldi.searchEngines.onTemplateUrlsChanged.addListener(() => loadEngines().then(render));
    seedEngines().then(loadEngines).then(render);
  }

  if (document.body) start();
  else document.addEventListener('DOMContentLoaded', start, { once: true });
})();
