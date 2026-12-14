(() => {
  'use strict';
  if (location.protocol !== 'https:' || !/^(?:(?:www|m|accountscenter|accounts)\.)?instagram\.com$/i.test(location.hostname)) return;
  // This embedded client is not associated with Instagram for passkeys.
  // Report that capability accurately. Instagram still handles every challenge.
  const pk = window.PublicKeyCredential;
  if (pk) {
    for (const name of ['isUserVerifyingPlatformAuthenticatorAvailable', 'isConditionalMediationAvailable']) {
      if (typeof pk[name] !== 'function') continue;
      try { Object.defineProperty(pk, name, { configurable:true, value:async () => false }); } catch {}
    }
  }
  function signingIn() {
    return /^(accountscenter|accounts)\./i.test(location.hostname) ||
      /^\/(accounts|auth_platform|challenge|checkpoint|two_factor|auth|oauth|passkeys|login)(\/|$)/i.test(location.pathname);
  }
  if (signingIn()) {
    // A single-page login can return to the feed without a new document.
    const watch = new MutationObserver(() => {
      if (signingIn()) return;
      watch.disconnect();
      start();
    });
    watch.observe(document, {childList:true,subtree:true});
    return;
  }
  start();
  function start() {
(() => {
  'use strict';
  if (location.protocol !== 'https:' || !/^(?:(?:www|m)\.)?instagram\.com$/i.test(location.hostname)) return;

  function route(input) {
    let url;
    try { url = new URL(input, location.href); } catch { return null; }
    if (url.protocol !== 'https:' || url.port || url.username || url.password || !/^(?:(?:www|m)\.)?instagram\.com$/i.test(url.hostname)) return null;
    const path = url.pathname.split('/').filter(Boolean);
    if (path.length >= 2 && !/^share$/i.test(path[0]) && /^reel$/i.test(path[1])) return path.length === 3 ? path[2] : '';
    if (path.length >= 2 && /^reels$/i.test(path[1])) return path.length===2 && path[0].toLowerCase()==='quietgram_example' ? null:'';
    if (!/^reels?$/i.test(path[0])) return null;
    return path.length === 2 && !/^(audio|trending|videos|create|explore|topics)$/i.test(path[1]) ? path[1] : '';
  }
  let locked = route(location.href) || null;
  const blocked = id => id === '' || (locked && id && id !== locked);
  const css = document.createElement('style');
  css.textContent = `
    /* Only the real header, personal story and navigation survive on Home.
       Search is rendered by iOS. Neither page paints Explore or the feed. */
    html[data-qg-clean],html[data-qg-clean] body {overflow:hidden!important;overscroll-behavior:none!important}
    html[data-qg-clean] body * {visibility:hidden!important}
    html[data-qg-clean] body :is([data-quiet-dock],[data-quiet-dock] *),
    html[data-qg-clean="home"] body :is([data-qg-top],[data-qg-top] *,[data-qg-own-story],[data-qg-own-story] *,[data-quiet-add],[data-quiet-add] *,[role="dialog"],[role="dialog"] *,dialog,dialog *),
    html[data-qg-clean] body :is(form:has(input[type="password"]),form:has(input[type="password"]) *) {visibility:visible!important}
    html[data-qg-clean="home"] body :is(article,[role="article"],[role="feed"],aside) {display:none!important}
    html[data-qg-clean="home"] body [data-qg-stories] {overflow:hidden!important;touch-action:none!important}
    a[href="/reels"],a[href="/reels/"],a[href^="/reels/?"],
    a[href="/reel/"],a[href="/reel"],[data-qg-hidden] {display:none!important}
    html[data-qg-lock],html[data-qg-lock] body {overflow:hidden!important;overscroll-behavior:none!important}
    html[data-qg-lock] * {scroll-snap-type:none!important;touch-action:pinch-zoom!important}
    html[data-qg-lock] video {touch-action:pinch-zoom!important}
    html[data-qg-lock] [role="button"][aria-label="Next reel"],
    html[data-qg-lock] button[aria-label="Next reel"],
    html[data-qg-lock] [aria-label="הריל הבא"] {display:none!important}
  `;

  function cleanSurface(){
    const root=document.documentElement;
    if(!root || !window.webkit?.messageHandlers?.quietDock || typeof root.setAttribute!=='function')return;
    const p=location.pathname.toLowerCase().replace(/\/+$/,'') || '/';
    let mode=p==='/'?'home':/^\/(explore|search)(\/|$)/.test(p)?'search':'';
    if(mode && (signingIn() || document.querySelector('input[type="password"],a[href^="/accounts/login"]')))mode='';
    if(mode) {
      if(root.getAttribute('data-qg-clean')!==mode)root.setAttribute('data-qg-clean',mode);
      for(const video of document.querySelectorAll('video')){
        if(!video.paused && !video.closest('[role="dialog"],dialog'))video.pause();
      }
    } else if(root.hasAttribute('data-qg-clean'))root.removeAttribute('data-qg-clean');
  }
  if(window.webkit?.messageHandlers?.quietDock && typeof document.addEventListener==='function'){
    cleanSurface();
    document.addEventListener('play',cleanSurface,true);
    window.addEventListener('quiet-location',cleanSurface);
    // Location and play events still apply the mask immediately. Coalesce
    // large React updates before scanning the same hidden videos again.
    let pendingClean=false;
    new MutationObserver(()=>{
      if(pendingClean)return;
      if(typeof window.requestAnimationFrame!=='function'){cleanSurface();return}
      pendingClean=true;
      window.requestAnimationFrame(()=>{pendingClean=false;cleanSurface()});
    }).observe(document,{childList:true,subtree:true});
  }
  function applyLock() {
    document.documentElement?.toggleAttribute('data-qg-lock', !!locked);
  }
  function sync() {
    const next = route(location.href);
    if (blocked(next)) {
      // A history traversal or a redirect bypassed the normal in-page URL checks.
      location.replace(locked ? '/reel/' + encodeURIComponent(locked) + '/' : '/');
      return;
    }
    locked = next || null;
    if (typeof window.dispatchEvent === "function") window.dispatchEvent(new Event("quiet-location"));
    applyLock();
  }

  for (const name of ['pushState','replaceState']) {
    const original = history[name];
    history[name] = function (...args) {
      if (args[2] != null && blocked(route(args[2]))) return;
      const result = original.apply(this, args);
      sync();
      return result;
    };
  }
  for (const event of ['pageshow','popstate','hashchange']) window.addEventListener(event, sync, true);

  // Keep text input and the regular feed independent of the viewer.
  const navItems = 'a[href], [role="link"], button, [role="button"], [role="tab"]';
  const tabLabel = /^(reels|רילס|סרטוני רילס)$/i;
  const nextLabel = /^(next|next reel|הבא|הריל הבא|הסרטון הבא)$/i;
  function label(el) {
    return (el.getAttribute('aria-label') || el.querySelector('svg[aria-label]')?.getAttribute('aria-label') ||
      el.querySelector('svg title')?.textContent || '').trim();
  }
  function feedButton(el) {
    const href = el.getAttribute('href');
    if(href && /^\/quietgram_example\/reels\/?(?:[?#].*)?$/i.test(href))return false;
    if (href) {const id=route(href);if(id!==null)return id===''}
    return tabLabel.test(label(el)) && !!el.closest('nav, [role="navigation"], header, footer, [role="tablist"]');
  }
  function update(el) {
    if (signingIn()) return;
    const hide = feedButton(el);
    if (el.hasAttribute('data-qg-hidden') !== hide) el.toggleAttribute('data-qg-hidden', hide);
  }
  function inspect(root) {
    if (root.nodeType !== 1) return;
    if (root.matches(navItems)) update(root);
    root.querySelectorAll(navItems).forEach(update);
  }
  function install() {
    if (!document.documentElement) return;
    if (!css.isConnected) (document.head || document.documentElement).appendChild(css);
    cleanSurface();
    applyLock();
    inspect(document.documentElement);
  }
  new MutationObserver(records => {
    if (!css.isConnected && document.documentElement) install();
    for (const r of records) {
      if (r.type === 'attributes' || r.addedNodes.length) {
        const parent = r.target.closest?.(navItems);
        if (parent) update(parent);
      }
      for (const node of r.addedNodes) inspect(node);
    }
  }).observe(document, {subtree:true, childList:true, attributes:true, attributeFilter:['href','aria-label','role']});
  install();
  document.addEventListener('DOMContentLoaded', install, {once:true});

  function stop(e) { e.preventDefault(); e.stopImmediatePropagation(); }
  const preventTransition = e => {
    if (signingIn()) return;
    const target = e.target.closest?.(navItems);
    if (!target) return;
    const link = target.closest('a[href]');
    if (feedButton(target) || (link && blocked(route(link.href))) ||
        (locked && nextLabel.test(label(target)))) stop(e);
  };
  for (const action of ['click', 'auxclick']) window.addEventListener(action, preventTransition, true);
  for (const type of ['touchmove','wheel']) {
    window.addEventListener(type, e => {
      if (!locked || e.touches?.length > 1 || e.ctrlKey) return;
      if (e.target.closest?.('input,textarea,[contenteditable="true"]')) return;
      stop(e);
    }, {capture:true, passive:false});
  }
  window.addEventListener('keydown', e => {
    if (locked && !e.target.closest?.('textarea,input,[contenteditable="true"]') &&
        ['ArrowDown','ArrowUp','PageDown','PageUp','Home','End',' ','j','k'].includes(e.key)) stop(e);
  }, true);
})();

// Apply the mobile layout only to Instagram's own navigation. Never replace
// the sign-in form, handle credentials, or read the contents of messages.
(() => {
  'use strict';
  if (location.protocol !== 'https:' || !/^(?:(?:www|m)\.)?instagram\.com$/i.test(location.hostname) ||
      typeof window.requestAnimationFrame !== 'function') return;
  const control = 'a[href],button,[role="link"],[role="button"]';
  const style = document.createElement('style');
  style.textContent = `
    @media (max-width: 760px) {
      #qg-profile-tools {box-sizing:border-box;display:flex;align-items:stretch;direction:ltr;gap:6px;width:100%;margin:9px 0 6px}
      #qg-profile-tools button{font:600 14px -apple-system,sans-serif;display:flex;flex-direction:column;align-items:flex-start;justify-content:center;gap:3px;border-radius:8px;min-height:52px;border:0;background:rgba(126,133,150,.13);color:inherit;flex:1;padding:9px 12px;white-space:nowrap}
      #qg-profile-tools button:first-child{flex:1;min-height:56px;font-size:15px;text-align:left}
      [data-qg-original-report]{display:none!important}
      [data-qg-grid]{display:grid!important;grid-template-columns:repeat(3,minmax(0,1fr))!important;gap:1px!important;width:100%!important;direction:ltr!important}
      [data-qg-grid] > [data-qg-grid-row]{display:contents!important}
      [data-qg-grid="rows"] > :not([data-qg-grid-row]):not(#qg-my-trials){grid-column:1/-1}
      [data-qg-grid]::before,[data-qg-grid]::after{display:none!important}
      [data-qg-grid] > [data-qg-grid-row] > *,[data-qg-grid="flat"] > *{width:100%!important;max-width:none!important;margin:0!important;min-width:0!important}
      #qg-my-trials{box-sizing:border-box;display:flex;position:relative;overflow:hidden;align-items:center;justify-content:center;isolation:isolate;width:100%;min-height:48px;margin:0;padding:0;border:0;background:transparent;color:inherit;font:600 14px -apple-system,sans-serif}
      [data-qg-grid] > #qg-my-trials{aspect-ratio:9/16;align-self:stretch;height:100%;background:#262626;color:white;text-shadow:0 1px 4px #0006}
      #qg-my-trials:active,#qg-new-highlight:active{opacity:.55}
      #qg-new-highlight{display:flex;flex-direction:column;align-items:center;justify-content:center;gap:6px;min-width:76px;width:76px;height:91px;flex:none;color:inherit;background:none;font:12px -apple-system,sans-serif;border:0;padding:0;box-sizing:border-box}
      #qg-new-highlight::before{content:'+';display:grid;place-items:center;font:300 34px -apple-system,sans-serif;width:61px;height:61px;border-radius:50%;border:1.5px solid rgba(142,148,158,.35)}
      #qg-new-highlight[data-circle]{position:absolute;top:0;z-index:1;width:73px;min-width:73px;height:88px;gap:5px;justify-content:flex-start;padding-top:2px;touch-action:manipulation}
      #qg-new-highlight[data-circle]::before{width:62px;height:62px;box-sizing:border-box;font:200 32px -apple-system,sans-serif}
      #qg-new-highlight[data-compact]{margin:8px 0 2px 14px}
      #qg-profile-tools small{font:400 13px -apple-system,sans-serif;opacity:.64}
      #qg-profile-tools button:active{opacity:.57}
      html[data-quiet-home] [data-qg-room]{overflow:visible!important}
      html[data-quiet-home] [data-qg-top]:not(svg) {
        display:inline-flex!important;align-items:center;justify-content:center;flex-shrink:0;
        position:relative!important;
      }
      html[data-qg-clean="home"] body [data-qg-create-menu] {
        box-sizing:border-box!important;position:fixed!important;inset:48px auto auto 12px!important;
        width:192px!important;max-height:147px!important;height:auto!important;padding:3px 0!important;margin:0!important;
        z-index:2147483646!important;color-scheme:light dark;background:Canvas!important;color:CanvasText!important;
        overflow:hidden!important;opacity:1!important;border:0!important;border-radius:16px!important;
        box-shadow:0 4px 25px #0003!important;transform:none!important;pointer-events:auto!important;
      }
      html[data-qg-clean="home"] body [data-qg-create-menu] :is(button,[role=button]){
        width:100%!important;min-height:36px!important;height:36px!important;box-sizing:border-box!important;display:flex!important;align-items:center!important;
        font:500 16px -apple-system,sans-serif!important;padding:0 10px!important;pointer-events:auto!important;
      }
      html[data-qg-clean="home"] [data-qg-create-menu] :is(button,[role=button]):active{background:#9992!important}
      html[data-qg-clean="home"] [data-qg-create-menu] * {pointer-events:auto!important}
      /* Enlarge the real anchor. A pseudo-element on its wrapper eats all taps. */
      html[data-quiet-home] [data-qg-top] :is(a[href],button,[role="button"]){
        position:relative!important;pointer-events:auto!important;touch-action:manipulation;
      }
      html[data-quiet-home] [data-qg-top="activity"] a[href]::after {
        content:"";position:absolute;inset:-11px;pointer-events:auto;
      }
      html[data-quiet-home] :is([data-qg-top="activity"],[data-qg-top="create"]):active{opacity:.48}
      html[data-quiet-home] :is([role=menu],[role=menu] *,[role=tooltip],[role=tooltip] *){visibility:visible!important}
      html[data-quiet-home] [data-qg-top="activity"] :is([role=status],[role=tooltip]){pointer-events:none!important}
    /* The native story now overlaps the web header. Hide only the duplicate
       tray, keeping the original activity popover and its count visible. */
    html[data-qg-clean="home"]:has([data-quiet-native]) body :is([data-qg-stories],[data-qg-own-story],[data-quiet-add]) {
        visibility:hidden!important;opacity:0!important;pointer-events:none!important;
    }
      html[data-quiet-home] [data-qg-top] {
        translate:var(--qg-offset,0) 0!important;
        overflow:visible!important;
        -webkit-tap-highlight-color:transparent;
      }
      html[data-quiet-home] [data-qg-top="wordmark"] {display:inline-flex!important;align-items:center;scale:1.1;transform-origin:center}
      html[data-quiet-home] [data-qg-own-story] {scale:1.07;transform-origin:50% 50%}
      html[data-quiet-home] [data-qg-top]:not([data-qg-top="wordmark"]) svg {width:25px!important;height:25px!important}
      html[data-quiet-home] [data-qg-stories] {
        direction:ltr!important;scrollbar-width:none!important;scroll-padding-inline:12px;overscroll-behavior-x:contain;
        -webkit-touch-callout:none; -webkit-user-select:none;
      }
      html[data-quiet-home] [data-qg-stories] :is(button,[role="button"],a) {
        -webkit-font-smoothing:antialiased;font-family:-apple-system,BlinkMacSystemFont,sans-serif;
      }
      html[data-quiet-home] [data-qg-stories] :is([role="button"],button,a) {touch-action:manipulation}
      html[data-quiet-home] [data-qg-stories] img {border-radius:50%;-webkit-user-drag:none}
      html[data-quiet-home] :is(article,[role="article"]) :is(button,[role="button"],a) {-webkit-tap-highlight-color:transparent}
      html[data-quiet-mobile] :is(main,section,[role="main"],[role="list"],ul)::-webkit-scrollbar {display:none}
      html[data-quiet-home] :is(main,[role="main"]) :is(article,[role="article"]) {
        border-block:0!important; margin-block:0 9px!important;
        font-family:-apple-system,BlinkMacSystemFont,sans-serif!important;
      }
      html[data-quiet-home] article header img {border-radius:50%}
      html[data-quiet-home] :is(article,[data-qg-stories]) :is(button,[role="button"],a) {transition:opacity 95ms}
      html[data-quiet-home] :is(article,[data-qg-stories]) :is(button,[role="button"],a):active {opacity:.58}
      @media(prefers-reduced-motion:no-preference) {
        html[data-quiet-home] [data-qg-stories] :is(button,[role="button"],a) {transition:scale 145ms ease-out}
        html[data-quiet-home] [data-qg-stories] :is(button,[role="button"],a):active {scale:.95}
      }
      [data-quiet-native]{opacity:0!important;pointer-events:none!important;visibility:hidden!important}
      html[data-quiet-mobile] :is(nav,header,a,button,[role="button"],[role="tab"]){
        -webkit-touch-callout:none;-webkit-user-select:none;user-select:none;touch-action:manipulation;
      }
      html[data-quiet-mobile] :is(input,textarea,[contenteditable="true"]){-webkit-user-select:text;user-select:text}
      html[data-quiet-mobile] :is(input,textarea):focus{font-size:max(16px,1em)!important}
      html[data-quiet-home] main article {
        width:100%!important;max-width:100%!important;margin-inline:0!important;
        border-inline:0!important;border-radius:0!important;box-sizing:border-box;
      }
      html[data-quiet-home] main article :is(img,video) {
        -webkit-user-drag:none;-webkit-touch-callout:none;
      }
      html[data-quiet-home] main article :is(header,footer) {font-size:14px}
      html[data-quiet-home] :is(header,main) :is(button,[role="button"],a):active {opacity:.66}
      html[data-quiet-home] :is(header,nav) a[href^="instagram://"] {display:none!important}
      html[data-quiet-home] :is(ul,[role="list"]):has(a[href^="/stories/"]) {
        scrollbar-width:none;overscroll-behavior-x:contain;
      }
      html[data-quiet-mobile] body {-webkit-text-size-adjust:100%}
      [data-quiet-dock] {
        display:flex!important; flex-direction:row!important; direction:ltr!important;
        align-items:center!important; justify-content:space-evenly!important;
        width:calc(100% - 36px)!important; max-width:450px!important; box-sizing:border-box!important;
        min-height:52px!important; height:52px!important; margin-inline:auto!important;
        padding:3px 6px!important; border-radius:29px!important;
        background:rgba(252,252,253,.87)!important; color:#08090b!important;
        -webkit-backdrop-filter:blur(22px) saturate(165%)!important;
        backdrop-filter:blur(22px) saturate(165%)!important;
        border:1px solid rgba(20,22,25,.09)!important;
        box-shadow:0 3px 18px rgba(0,0,0,.10),inset 0 1px 1px rgba(255,255,255,.6)!important;
        -webkit-user-select:none!important; -webkit-tap-highlight-color:transparent;
      }
      [data-quiet-shell] {
        background:transparent!important; box-shadow:none!important;
        border-top:0!important; overflow:visible!important;
      }
      [data-quiet-dock][data-quiet-fixed] {
        position:fixed!important; bottom:5px!important; left:0!important; right:0!important;
        top:auto!important; z-index:10;
      }
      [data-quiet-dock] > [data-quiet-item] {
        min-width:0!important; min-height:44px!important; height:44px!important;
        display:flex!important; align-items:center!important; justify-content:center!important;
        flex:1 1 0!important; border-radius:25px!important; padding:0!important;
        -webkit-tap-highlight-color:transparent;transition:background-color .16s,transform .16s;
      }
      [data-quiet-dock] > [data-quiet-item]:active {transform:scale(.93)}
      [data-quiet-dock] > [data-quiet-item="home"] {order:1}
      [data-quiet-dock] > [data-quiet-item="new"] {order:2}
      [data-quiet-dock] > [data-quiet-item="inbox"] {order:3}
      [data-quiet-dock] > [data-quiet-item="search"] {order:4}
      [data-quiet-dock] > [data-quiet-item="other"] {order:5}
      [data-quiet-dock] > [data-quiet-item="profile"] {order:6}
      [data-quiet-dock] > [data-quiet-active] {background:rgba(0,0,0,.075)!important}
      [data-quiet-dock] [data-quiet-item] svg {width:25px!important;height:25px!important}
      [data-quiet-dock] [data-quiet-item="profile"] img {border-radius:50%!important;object-fit:cover}
      [data-quiet-dock] > [data-quiet-skip], [data-quiet-promo] {display:none!important}
      html[data-quiet-mobile] body {font-family:-apple-system,BlinkMacSystemFont,"Helvetica Neue","Apple Color Emoji",sans-serif;-webkit-text-size-adjust:100%;-webkit-font-smoothing:antialiased}
      html[data-quiet-mobile] :is(main,[role="main"]) :is(button,input,textarea,[role="button"],[dir="auto"]) {font-family:-apple-system,BlinkMacSystemFont,"Helvetica Neue","Apple Color Emoji",sans-serif!important}
      html[data-quiet-home] [data-qg-stories] :is(span,[dir="auto"]) {font-size:12px!important;line-height:16px!important}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(h1,h2){font-size:20px!important;line-height:25px!important;letter-spacing:-.35px}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(a,button,[role="button"]):not(#qg-profile-tools button) {font-size:14px!important}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(li,li span) {font-size:14px!important;line-height:18px!important}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(li strong,li b,li [title]) {font-size:17px!important;font-weight:600!important;font-variant-numeric:tabular-nums}
      html[data-quiet-mobile][data-qg-type="inbox"] main :is(h1,h2){font-size:20px!important;line-height:25px!important;letter-spacing:-.3px}
      html[data-quiet-mobile][data-qg-type="inbox"] main :is(a[href*="/direct/t/"],[role="listitem"]) span[dir="auto"] {font-size:15px!important;line-height:20px!important}
      html[data-quiet-mobile][data-qg-type="inbox"] main time {font-size:13px!important}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(h1,h2){font:650 18px/23px -apple-system,BlinkMacSystemFont,sans-serif!important;letter-spacing:-.28px}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(li strong,li b,li [title]){font-size:16px!important;line-height:20px!important;font-weight:650!important}
      html[data-quiet-mobile][data-qg-type="profile"] main header [dir="auto"]{letter-spacing:-.12px;overflow-wrap:anywhere}
      html[data-quiet-mobile][data-qg-type="profile"] main header a[href*="/stories/highlights/"] img{border-radius:50%;object-fit:cover}
      html[data-quiet-mobile][data-qg-type="profile"] main header :is(a[href^="/accounts/edit"],button[data-qg-edit]){border-radius:9px!important;min-height:32px!important;display:flex;justify-content:center;align-items:center;font-weight:600!important}
      html[data-quiet-mobile] #qg-profile-tools{gap:5px;margin:10px 0 8px;min-height:56px}
      html[data-quiet-mobile] #qg-profile-tools button:first-child{font-size:14px;gap:0;padding:9px 13px;border-radius:10px;letter-spacing:-.12px;background:rgba(133,144,168,.13);white-space:normal;min-width:0}
      html[data-quiet-mobile] #qg-profile-tools button[data-qg-open-settings]{flex:none;align-items:center;justify-content:center;width:44px;padding:0;border-radius:10px}
      html[data-quiet-mobile][data-qg-type="inbox"] main :is(input[type="search"],input[placeholder*="Search" i],input[placeholder*="חיפוש"]){font-size:16px!important;min-height:40px!important;line-height:20px!important}
      html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"]{min-height:68px;box-sizing:border-box;-webkit-tap-highlight-color:transparent;touch-action:manipulation}
      html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"] img{border-radius:50%;object-fit:cover}
      html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"] :is(span,strong)[dir="auto"]{font:inherit;letter-spacing:-.17px}
      html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"] strong{font-weight:650!important}
      html[data-quiet-mobile][data-qg-type="inbox"] main{padding-bottom:calc(80px + env(safe-area-inset-bottom))!important;scroll-padding-bottom:100px}
      html[data-qg-chat] :is(main,[role="main"]) :is([dir="auto"],textarea,[contenteditable="true"]){font-family:-apple-system,BlinkMacSystemFont,"Apple Color Emoji",sans-serif!important;-webkit-text-size-adjust:100%}
      html[data-qg-chat] :is([role="row"],[role="listitem"],[role="log"]) [dir="auto"]:not(time){font-size:16px!important;line-height:21px!important;letter-spacing:-.18px;overflow-wrap:anywhere}
      html[data-qg-chat] :is([contenteditable="true"],textarea,[role="textbox"]){font-size:16px!important;line-height:21px!important;caret-color:#5261f5}
      html[data-qg-chat] :is(time,[role="separator"]){font-size:12px!important;line-height:16px!important}
      html[data-qg-chat] :is(header,[role="banner"]) :is(button,[role="button"]){min-height:40px}
      html[data-qg-chat] :is([role="textbox"],textarea){scroll-margin-bottom:18px}
      html[data-qg-chat] :is(a,button,[role="button"]){-webkit-tap-highlight-color:transparent}
      html[data-qg-chat] :is(a,button,[role="button"]):active{opacity:.62}
      html[data-qg-chat] [role="log"]{overscroll-behavior-y:contain;-webkit-overflow-scrolling:touch}
      html[data-qg-settings] :is(main,[role="main"]) :is(input,textarea,[role="textbox"]){font-size:16px!important;line-height:21px}
      html[data-qg-settings] :is(main,[role="main"]) :is(h1,h2){font-size:19px!important;font-weight:650;line-height:24px}
      html[data-qg-settings] :is(main,[role="main"]) a[href^="/accounts/"]{font:400 16px/21px -apple-system,sans-serif;min-height:44px}
      html[data-quiet-mobile] #qg-profile-tools button small {font-size:13px;line-height:17px}
      @media(prefers-reduced-motion:no-preference) {
        html[data-quiet-mobile] #qg-profile-tools {animation:qg-appear .16s ease-out}
        html[data-quiet-mobile][data-qg-type="profile"] main header :is(button,[role="button"]),
        html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"] {transition:opacity .11s ease-out}
        html[data-quiet-mobile][data-qg-type="profile"] main header :is(button,[role="button"]):active,
        html[data-quiet-mobile][data-qg-type="inbox"] main a[href*="/direct/t/"]:active {opacity:.65}
        @keyframes qg-appear {from{opacity:.2} to{opacity:1}}
      }
      html[data-quiet-mobile] a,html[data-quiet-mobile] button { -webkit-tap-highlight-color:transparent; }
      @media(prefers-reduced-motion:reduce){[data-quiet-dock]>[data-quiet-item]{transition:none!important}}
    }
    @media(max-width:760px) and (prefers-color-scheme:dark) {
      [data-quiet-dock]{background:rgba(29,29,31,.89)!important;color:#fff!important;
        border-color:rgba(255,255,255,.18)!important;box-shadow:0 2px 18px #0004!important}
      [data-quiet-dock] > [data-quiet-active]{background:rgba(255,255,255,.14)!important}
    }
  `;
  function path(el) {
    const href=el.getAttribute('href');
    if (!href) return '';
    try {
      const u=new URL(href,location.href);
      if (u.protocol!=='https:' || !/^(?:(?:www|m)\.)?instagram\.com$/i.test(u.hostname)) return '';
      return u.pathname.replace(/\/+$/,'') || '/';
    } catch { return ''; }
  }
  function kind(el) {
    const p=path(el);
    if(el.hasAttribute('data-qg-hidden') || /^\/reels?$/.test(p)) return 'skip';
    if(p==='/') return 'home';
    if(/^\/direct(?:\/|$)/.test(p)) return 'inbox';
    if(/^\/(explore|search)(?:\/|$)/.test(p)) return 'search';
    if(/^\/create(?:\/|$)/.test(p)) return 'new';
    const label=(el.getAttribute('aria-label') || el.querySelector('svg[aria-label]')?.getAttribute('aria-label') ||
      el.querySelector('svg title')?.textContent || '').trim();
    if(/^(home|בית|דף הבית)$/i.test(label)) return 'home';
    if(/^(messenger|direct|messages|הודעות|הודעות ישירות)$/i.test(label)) return 'inbox';
    if(/^(explore|search|חיפוש|גילוי)$/i.test(label)) return 'search';
    if(/^(new post|create|יצירה|פוסט חדש)$/i.test(label)) return 'new';
    if(/^(reels|רילס)$/i.test(label)) return 'skip';
    if(/^(profile|פרופיל)$/i.test(label) || el.querySelector('img') ||
        (/^\/[\w.]+$/.test(p) && !/^\/(accounts|notifications|activity|stories|more)$/.test(p))) return 'profile';
    return 'other';
  }
  let openedLogin=false, dock=null, shell=null, queued=false;
  const bridge=window.webkit?.messageHandlers?.quietDock;
  let previous='', generation=0;
  function present(items) {
    if(!bridge)return;
    const signature=JSON.stringify(items);
    if(previous===signature)return;
    previous=signature;
    const token=++generation, row=dock;
    if(!items.length) row?.removeAttribute('data-quiet-native');
    try {
      bridge.postMessage(items).then(ok=>{
        if(token!==generation || !row || row!==dock)return;
        row.toggleAttribute('data-quiet-native',!!ok && !!items.length);
        if(!ok && items.length)previous='';
      }).catch(()=>{if(token===generation){row?.removeAttribute('data-quiet-native');previous=''}});
    } catch {row?.removeAttribute('data-quiet-native');previous=''}
  }
  // Limit layout changes to the app header and the first stories tray. Keep
  // Instagram's actual controls, accessibility names and press handlers intact.
  let topRow=null, tray=null, needsLayout=true, lastWidth=0, lastLayout=0, layoutRetry=0;
  // Scope to the current user's add-to-story tile on Home. A regular story
  // carries no lower-corner creation badge and should open normally.
  function hasStoryBadge(tile) {
    const face=tile.querySelector('img')?.getBoundingClientRect();
    if(!face || face.width<48 || face.width>110 || Math.abs(face.height-face.width)>5)return false;
    for(const svg of tile.querySelectorAll('svg')) {
      const r=svg.getBoundingClientRect();
      const x=(r.left+r.width/2-face.left)/face.width;
      const y=(r.top+r.height/2-face.top)/face.height;
      if(r.width>=8 && r.width<=26 && r.height>=8 && r.height<=26 &&
          y>.62 && y<1.12 && ((x>-.12 && x<.38)||(x>.62 && x<1.12)))return true;
    }
    return false;
  }
  function addTile(tray) {
    if(!tray?.isConnected || location.pathname!=='/' || signingIn())return null;
    const candidates=[tray,...tray.querySelectorAll('button,[role="button"],a,[role="link"]')];
    for (const tile of candidates.slice(0,14)) {
      if(!tile.getBoundingClientRect)continue;
      const r=tile.getBoundingClientRect();
      if(r.width<54 || r.width>125 || r.height<54 || r.height>145 || !hasStoryBadge(tile))continue;
      if(tile.closest('article,[role="dialog"],[data-quiet-dock]'))continue;
      const label=(tile.getAttribute('aria-label')||'')+' '+(tile.innerText||'');
      if(/your story|add to (your )?story|create (a )?story|הסטורי שלך|הסטורי שלי|הוספה לסטורי|הוספת סטורי|יצירת סטורי|הסיפור שלך|הוספה לסיפור|יצירת סיפור/i.test(label) ||
         (tile===tray && !path(tile)))return tile;
    }
    return null;
  }
  let myTile=null;
  function refreshAddTile() {
    if(!bridge)return;
    if(myTile?.isConnected && hasStoryBadge(myTile) && (tray===myTile || tray?.contains(myTile)))return;
    myTile?.removeAttribute('data-quiet-add');
    myTile=addTile(tray);
    if(myTile)myTile.setAttribute('data-quiet-add','');
  }
  // The site's own trusted tap must reach its real upload input. Never
  // synthesize a click, set a file value, or press a share/publish control.
  if(bridge) {
    let armedUntil=0;
    function armStory(e) {
      if(!e.isTrusted || signingIn() || e.defaultPrevented)return;
      const option=e.target?.closest?.('[data-qg-create-menu] [role=button],[data-qg-create-menu] button');
      if(location.pathname==='/' && option && /^(story|סטורי|סיפור)$/i.test((option.innerText||'').trim())){
        armedUntil=Date.now()+3500;
        bridge.postMessage(['story-picker','prepare']).catch(()=>{});
        return;
      }
      if(location.pathname==='/' && myTile?.isConnected &&
          myTile.contains(e.target) && hasStoryBadge(myTile) &&
          !document.querySelector('[role="dialog"][aria-modal="true"],dialog[open]')) {
        armedUntil=Date.now()+3500;
        bridge.postMessage(['story-picker','prepare']).catch(()=>{});
      }
    }
    window.addEventListener('pointerdown',armStory,true);
    window.addEventListener('click',e=>{
      if(e.isTrusted && !signingIn()){
        const top=location.pathname==='/' && e.target?.closest?.('[data-qg-top]');
        const kind=top && top.getAttribute?.('data-qg-top');
        if(kind==='create'||kind==='activity'){
          const link=top.closest('a[href]')||top.querySelector('a[href]');
          e.preventDefault();e.stopImmediatePropagation();
          bridge.postMessage(['home-action',kind,link?path(link):'',window.quietTarget?.('profile')?.[1]||'']).catch(()=>{});
          return;
        }
        const report=e.target?.closest?.('a[href]');
        const action=e.target?.closest?.('a[href],button,[role=button]');
        if(/^\/(?:quietgram_example\/)?(?:reels?|p)\/[\w-]+\/?$/.test(location.pathname) && action &&
          (/^(view insights|see insights|הצגת נתוני שימוש|הצגת נתוני השימוש|צפייה בנתוני שימוש|הצגת תובנות)$/i.test((action.innerText||'').trim()) ||
          (report?.origin===location.origin && /^\/insights\/(media|reel|post)\//.test(report.pathname)))){
          e.preventDefault();e.stopImmediatePropagation();
          bridge.postMessage(['clip-insights']).catch(()=>{});return;
        }
        if(report && report.origin===location.origin && /^\/(accounts\/insights|insights|professional_dashboard)\/?$/.test(report.pathname)){
          e.preventDefault();e.stopImmediatePropagation();
          bridge.postMessage(['insights']).catch(()=>{});
          return;
        }
      }
      if(e.isTrusted)armStory(e);
      if(signingIn() || !(Date.now()<armedUntil || /^\/stories\/create\/?$/i.test(location.pathname)))return;
      const input=e.target;
      if(input?.tagName!=='INPUT' || input.type!=='file')return;
      const accepted=(input.accept||'').toLowerCase();
      if(accepted && !/(image|video|\.jpg|\.jpeg|\.png|\.mp4|\.mov)/.test(accepted))return;
      const video=!accepted || /video|\.mp4|\.mov/.test(accepted);
      armedUntil=0;
      bridge.postMessage(['story-picker',video?'media':'image']).catch(()=>{});
    },true);
  }
  function decorateHome() {
    const innerWidth=window.innerWidth;
    if (window.innerWidth!==lastWidth || (topRow?.isConnected && topRow.querySelectorAll('[data-qg-top]').length!==3)) {
      if(topRow?.isConnected) {
        topRow.querySelectorAll('[data-qg-top]').forEach(el=>{el.removeAttribute('data-qg-top');el.style.removeProperty('--qg-offset')});
      }
      topRow=null;tray=null;lastWidth=window.innerWidth; needsLayout=true;
    }
    if (!needsLayout && topRow?.isConnected && tray?.isConnected) return;
    if(!needsLayout && Date.now()-lastLayout<300) {
      if(!layoutRetry && typeof setTimeout==='function')layoutRetry=setTimeout(()=>{layoutRetry=0;schedule()},320);
      return;
    }
    lastLayout=Date.now();
    needsLayout=false;
    // Mobile layouts can have an unlabelled wordmark and two icon controls.
    // Use the real 44pt top row, never a post header or a full-screen modal.
    if(!topRow?.isConnected || lastWidth!==innerWidth) {
      const headers=new Set(document.querySelectorAll('header,nav,[role="banner"]'));
      for(const svg of Array.from(document.querySelectorAll('svg')).slice(0,10)){
        const r=svg.getBoundingClientRect();
        if(r.width<86 || r.width>139 || r.top>36 || r.top<0)continue;
        for(let n=svg.parentElement;n && n!==document.body;n=n.parentElement) {
          const b=n.getBoundingClientRect();
          if(b.height>68)break;
          if(b.width>=innerWidth*.88 && b.height>=36)headers.add(n);
        }
      }
      for(const row of headers) {
        if(row.closest('article,[role="dialog"],[data-quiet-dock]'))continue;
        const box=row.getBoundingClientRect();
        if(box.width<.88*innerWidth || box.top< -2 || box.top>16 || box.height<36 || box.height>68)continue;
        const marks=Array.from(row.querySelectorAll('svg')).filter(svg=>{
          const r=svg.getBoundingClientRect();
          return r.width>=19 && r.height>=19 && r.height<=36;
        });
        const brand=marks.find(svg=>{const w=svg.getBoundingClientRect().width;return w>=86 && w<=139});
        if(!brand || marks.length!==3)continue;
        const pair=marks.filter(el=>el!==brand).sort((a,b)=>a.getBoundingClientRect().left-b.getBoundingClientRect().left);
        if(pair.some(el=>el.getBoundingClientRect().width>35))continue;
        const right=brand.getBoundingClientRect().left>box.left+box.width*.5;
        const actions=pair.map(svg=>{
          const button=svg.closest(control)||svg;
          let parent=button.parentElement;
          let target=button;
          while(parent && parent!==row && parent.getBoundingClientRect().width<=48 && parent.getBoundingClientRect().height<=48){
            if(parent.getBoundingClientRect().width>0)target=parent;
            parent=parent.parentElement;
          }
          return target;
        });
        const activity=actions.findIndex((a,i)=>/^\/(accounts\/activity|notifications|activity)(\/|$)/.test(path(pair[i].closest(control)||a)) ||
          /notifications|activity|התראות|פעילות/i.test(pair[i].getAttribute('aria-label')||''));
        const heart=activity===-1?(right?0:1):activity;
        const controls=[brand.closest(control)||brand,actions[1-heart],actions[heart]];
        if(new Set(controls).size!==3 || controls.some((el,i)=>el===row || !row.contains(el) ||
           el.getBoundingClientRect().width>(i===0?170:54)))continue;
        const center=box.left+box.width*.5;
        const targets=[center,box.left+37,box.right-37];
        const symbols=[brand,pair[1-heart],pair[heart]];
        const moves=symbols.map((el,i)=>{const r=el.getBoundingClientRect();return targets[i]-r.left-r.width/2});
        controls.forEach((node,i)=>{
          const old=parseFloat(node.style.getPropertyValue('--qg-offset'))||0;
          node.setAttribute('data-qg-top',['wordmark','create','activity'][i]);
          node.style.setProperty('--qg-offset',Math.round(2*(old+moves[i]))/2+'px');
          for(let parent=node.parentElement;parent && parent!==row;parent=parent.parentElement) {
            parent.setAttribute('data-qg-room','');
          }
        });
        topRow=row;
        break;
      }
    }
    if(!tray?.isConnected) {
      const images=document.querySelectorAll('img,canvas');
      for(let i=0;i<Math.min(22,images.length);i++) {
        const el=images[i],rect=el.getBoundingClientRect();
        if(rect.top<28 || rect.top>105 || rect.width<54 || rect.width>100 ||
           Math.abs(rect.width-rect.height)>4 || el.closest('article,[role="dialog"],header,[data-quiet-dock]'))continue;
        for(let card=el.parentElement;card && card!==document.body;card=card.parentElement) {
          const box=card.getBoundingClientRect();
          if(box.height>160)break;
          if(box.width<74 || box.width>120 || box.height<92 || box.height>142 ||
             !card.matches('a,button,[role="button"],[role="link"]'))continue;
          for(let strip=card.parentElement;strip && strip!==document.body;strip=strip.parentElement) {
            const b=strip.getBoundingClientRect();
            if(b.height>175)break;
            if(b.width<innerWidth*.70 || b.height<90 || b.height>167)continue;
            if(!strip.querySelector('canvas') && strip.querySelectorAll('img').length<2)continue;
            strip.setAttribute('data-qg-stories','');
            tray=strip;
            break;
          }
          if(!tray?.isConnected) {
            card.setAttribute('data-qg-stories','');
            tray=card;
          }
          break;
        }
        if(tray?.isConnected)break;
      }
    }
    const logo=document.querySelector('header svg[aria-label="Instagram" i],nav svg[aria-label="Instagram" i],[role="banner"] svg[aria-label="Instagram" i],svg[aria-label="Instagram" i]');
    if(!topRow?.isConnected && logo && !logo.closest('article,[role="dialog"],[data-quiet-dock]')) {
      let row=logo.parentElement;
      for(let n=0;row && n<9 && row!==document.body;n++,row=row.parentElement) {
        const bounds=row.getBoundingClientRect();
        if(bounds.top>95 || bounds.height>82) break;
        if(bounds.width<innerWidth*.76 || bounds.height<32)continue;
        if(row.querySelector('input,textarea,[role="search"]'))break;
        const nodes=Array.from(row.querySelectorAll(control)).filter(el=>el.getBoundingClientRect().width>0);
        const plus=nodes.find(el=>kind(el)==='new' || /^(create|new post|יצירה|יצירת פוסט|פוסט חדש|הוספה)$/i.test(el.querySelector('svg')?.getAttribute('aria-label')||''));
        const heart=nodes.find(el=>/^\/(accounts\/activity|notifications|activity)(\/|$)/.test(path(el)) ||
          /^(activity|notifications|activity feed|התראות|פעילות|עדכוני פעילות)$/i.test(el.querySelector('svg')?.getAttribute('aria-label')||el.getAttribute('aria-label')||''));
        if(!plus || !heart || plus===heart)continue;
        const brand=logo.closest(control)||logo;
        if(nodes.some(el=>![plus,heart,brand].some(v=>el.contains(v)||v.contains(el))))break;
        if(brand.contains(plus)||brand.contains(heart)||plus.contains(brand)||heart.contains(brand))break;
        const targets=[brand,plus,heart];
        const middle=bounds.left+bounds.width/2;
        const sides=[bounds.left+37,bounds.right-37];
        const centers=[middle,...sides];
        const rects=targets.map(node=>node.getBoundingClientRect());
        if(rects.some((rect,i)=>rect.width<12 || rect.width>(i===0?178:70)))break;
        const offsets=rects.map((rect,i)=>centers[i]-rect.left-rect.width/2);
        targets.forEach((node,i)=>{
          const old=parseFloat(node.style.getPropertyValue('--qg-offset'))||0;
          node.setAttribute('data-qg-top',['wordmark','create','activity'][i]);
          node.style.setProperty('--qg-offset',Math.round(old+offsets[i])+'px');
        });
        topRow=row;
        break;
      }
    }
    if(!tray?.isConnected) {
      for(const list of document.querySelectorAll('ul,[role="list"]')) {
        if(list.closest('article,[role="dialog"],[data-quiet-dock]'))continue;
        const bounds=list.getBoundingClientRect();
        if(bounds.top < -160 || bounds.top>165 || bounds.height<66 || bounds.height>155 || bounds.width<innerWidth*.72)continue;
        if(list.querySelectorAll('a[href^="/stories/"],canvas').length<2)continue;
        list.setAttribute('data-qg-stories','');
        tray=list;
        break;
      }
    }
  }
  // Use only the profile thumbnail already loaded in the tab row. Do not
  // fetch another URL or send cookies, page text or media to a server.
  let lastPhoto='', avatar='';
  function tabPhoto(el) {
    const img=el?.querySelector('img');
    if(!img?.complete || !img.naturalWidth || !img.currentSrc)return '';
    if(lastPhoto===img.currentSrc)return avatar;
    lastPhoto=img.currentSrc;avatar='';
    try {
      const bitmap=document.createElement('canvas');
      bitmap.width=bitmap.height=72;
      bitmap.getContext('2d').drawImage(img,0,0,72,72);
      avatar=bitmap.toDataURL('image/jpeg',.89).split(',')[1]||'';
    } catch {} // Cross-origin images use the standard profile glyph.
    return avatar;
  }
  let mountedTrial=false,previewPosition='',positionPending=false;
  function positionPreview(){
    if(!mountedTrial||positionPending)return;
    positionPending=true;
    requestAnimationFrame(()=>{
      positionPending=false;
      const tile=document.querySelector('[data-qg-grid] > #qg-my-trials');
      const box=tile?.getBoundingClientRect();
      const geometry=box && box.bottom>54 && !document.querySelector('[role="dialog"][aria-modal="true"]') ?
        [box.left,box.top+window.scrollY,box.width,box.height,innerWidth].map(n=>n.toFixed(2)):[];
      const key=geometry.join('/');
      if(key!==previewPosition){
        previewPosition=key;
        bridge.postMessage(['trial-preview',...geometry]).catch(()=>{});
      }
    });
  }
  if(bridge)window.addEventListener('scroll',positionPreview,{capture:true,passive:true});
  // Preserve Instagram's real links and order. Reflow only a verified three-column grid.
  function trialGrid() {
    const selector='a[href*="/reel/"],a[href*="/p/"]';
    const links=Array.from(document.querySelectorAll(selector)).filter(a=>{
      if(a.closest('header,nav,aside,[role="dialog"],[data-quiet-dock]') || !/^\/(?:quietgram_example\/)?(?:reel|p)\/[\w-]+$/i.test(path(a)))return false;
      const r=a.getBoundingClientRect();
      return r.width>innerWidth*.22 && r.width<innerWidth*.39;
    });
    if(links.length<3)return null;
    const [first,second,third]=links;
    const rect=first.getBoundingClientRect();
    if([second,third].some(a=>Math.abs(a.getBoundingClientRect().top-rect.top)>6))return null;
    let row=first.parentElement;
    while(row && !row.contains(third))row=row.parentElement;
    if(!row||row.closest('nav')||row.matches('main,body,html')||row.querySelector('header,nav,[role="tablist"],#qg-my-trials'))return null;
    const parent=row.parentElement;
    const grouped=links[3] && !row.contains(links[3]) && parent?.contains(links[3]) &&
        !parent.matches('main,body,html') && !parent.querySelector('header,nav,[role="tablist"],#qg-my-trials');
    if(grouped && getComputedStyle(row).position==='absolute')return null;
    return {grid:grouped?parent:row,grouped,first};
  }
  function trialEntry(active) {
    let entry=document.getElementById?.('qg-my-trials');
    const clear=()=>{
      document.querySelectorAll('[data-qg-grid],[data-qg-grid-row]').forEach(n=>{
        n.removeAttribute('data-qg-grid');n.removeAttribute('data-qg-grid-row');
      });
    };
    if(!active){
      if(entry||mountedTrial){entry?.remove();clear();entry=null}
    } else if(!entry?.closest('[data-qg-grid]')){
      if(!entry && mountedTrial)clear();
      const target=trialGrid();
      if(!entry){
        entry=document.createElement('button');entry.id='qg-my-trials';entry.type='button';
        entry.textContent='Trial reels';
        entry.addEventListener('click',e=>{e.preventDefault();e.stopPropagation();if(e.isTrusted)bridge.postMessage(['my-trials']).catch(()=>{})});
      }
      if(target){
        const {grid,grouped}=target;
        if(grouped)for(const r of grid.children)if(r.querySelector('a[href]'))r.setAttribute('data-qg-grid-row','');
        grid.setAttribute('data-qg-grid',grouped?'rows':'flat');
        grid.prepend(entry);
        // The floating dock otherwise covers the label on short screens.
        const initialY=window.scrollY;
        requestAnimationFrame(()=>{
          if(!entry.isConnected || window.scrollY!==initialY)return;
          const bounds=entry.getBoundingClientRect();
          const amount=bounds.top+bounds.height/2+24-(innerHeight-60);
          if(amount<=0 || amount>220 || bounds.top<innerHeight*0.48)return;
          let scroller=grid.parentElement;
          while(scroller && scroller!==document.body){
            if(scroller.scrollHeight>scroller.clientHeight+10 && /auto|scroll/.test(getComputedStyle(scroller).overflowY))break;
            scroller=scroller.parentElement;
          }
          const target=scroller && scroller!==document.body ? scroller:window;
          target.scrollBy({top:amount,behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'});
        });
      } else if(!entry.isConnected){
        let row=document.querySelector('a[href^="/quietgram_example/reels"]');
        for(let i=0;row && i<7;i++,row=row.parentElement) {
          const r=row.getBoundingClientRect();
          if(r.width<innerWidth*.8 || r.height<24 || r.height>74 || row.querySelectorAll('a').length<2)continue;
          if(!row.parentElement || getComputedStyle(row.parentElement).flexDirection==='row' && getComputedStyle(row.parentElement).display==='flex')continue;
          row.after(entry);break;
        }
      }
    }
    if(active && entry?.parentElement?.getAttribute('data-qg-grid')==='rows'){
      for(const r of entry.parentElement.children)if(r!==entry && !r.hasAttribute('data-qg-grid-row') && r.querySelector('a[href]'))r.setAttribute('data-qg-grid-row','');
    }
    const mounted=!!entry?.isConnected;
    if(mountedTrial!==mounted){mountedTrial=mounted;previewPosition='';bridge.postMessage(['trial-entry',mounted?'shown':'hidden']).catch(()=>{})}
    if(mounted)positionPreview();
  }
  let lastViewsRequest=0;
  function updateViews(){
    const sub=document.querySelector('#qg-profile-tools small');
    if(!sub || !bridge)return;
    const id=++lastViewsRequest;
    bridge.postMessage(['profile-views']).then(value=>{
      if(id!==lastViewsRequest || !sub.isConnected)return;
      const label=typeof value==='string' && value ? value:'View insights';
      if(sub.textContent!==label)sub.textContent=label;
    }).catch(()=>{});
  }
  window.quietUpdateViews=updateViews;
  function mountHighlight(){
    let add=document.getElementById('qg-new-highlight');
    const links=[...document.querySelectorAll('a[href*="/stories/highlights/"],a[aria-label*="highlight" i],a[aria-label*="הצגת הנבחר"]')]
      .filter(n=>!n.closest('aside,nav,article,[role="dialog"]') && n.closest('li') && n.getBoundingClientRect().width>28);
    const list=links[0]?.closest('ul');
    const tools=document.getElementById('qg-profile-tools');
    if(!list && !tools)return;
    if(!add){
      add=document.createElement('button');add.type='button';add.id='qg-new-highlight';
      add.setAttribute('aria-label','New highlight');add.textContent='New';
      add.addEventListener('click',event=>{
        event.preventDefault();event.stopPropagation();
        if(event.isTrusted)bridge.postMessage(['new-highlight']).catch(()=>{});
      });
    }
    // Instagram uses a 1pt virtual list with absolutely positioned 73pt cells.
    // Keep the original anchors and scroll container intact.
    if(list && list.parentElement){
      const host=list.parentElement;
      const dir=getComputedStyle(list).direction==='rtl' ? -1:1;
      list.style.translate=(dir*78)+'px 0px';
      const cells=links.filter(n=>n.closest('ul')===list).map(n=>n.closest('li').getBoundingClientRect());
      const box=host.getBoundingClientRect(),rtl=getComputedStyle(list).direction==='rtl';
      if(getComputedStyle(host).position==='static')host.style.position='relative';
      add.removeAttribute('data-compact');add.setAttribute('data-circle','');
      add.style.left= Math.round((rtl ? Math.max(...cells.map(c=>c.right))+5 : Math.min(...cells.map(c=>c.left))-78) - box.left + host.scrollLeft)+'px';
      add.style.top=Math.round(cells[0].top-box.top)+'px';
      if(add.parentElement!==host)host.appendChild(add);
    } else if(!add.isConnected){
      add.setAttribute('data-compact','');tools.after(add);
    }
  }
  function creatorTools(slots) {
    const mine=slots.find(x=>x.key==='profile')?.el;
    const p=location.pathname.toLowerCase().replace(/\/+$/,'');
    const existing=document.getElementById?.('qg-profile-tools');
    if(!bridge||!mine||path(mine).toLowerCase()!=='/quietgram_example'||!['/quietgram_example','/quietgram_example/reels'].includes(p)){
      existing?.remove();
      document.getElementById?.('qg-new-highlight')?.remove();
      if(bridge)trialEntry(false);
      document.querySelectorAll('[data-qg-original-report]').forEach(e=>e.removeAttribute('data-qg-original-report'));
      return;
    }
    trialEntry(p==='/quietgram_example/reels');
    mountHighlight();

    const summary=/([\d.,]+[KMB]?)\s*(?:views? in the last 30 days|צפיות ב[־\s-]*30 הימים האחרונים)/i;
    for(const node of document.querySelectorAll('main a[href*="/insights"],main header span,main [role="button"],main a[href*="professional_dashboard"],main [data-qg-original-report]')){
      if(node.closest('#qg-profile-tools,article') || node.querySelector('img,video,input'))continue;
      const label=node.textContent.trim().replace(/[\u200e\u200f]/g,'');
      if(label.length>100 || /edit profile|עריכת פרופיל|share profile|שיתוף פרופיל/i.test(label))continue;
      const found=label.match(summary);
      if(!found && !/^(your dashboard|professional dashboard|view insights|הצגת נתוני שימוש|לוח בקרה מקצועי)$/i.test(label))continue;

      if(!node.hasAttribute('data-qg-original-report'))node.setAttribute('data-qg-original-report','');
    }
    if(existing?.isConnected)return;
    const edit=Array.from(document.querySelectorAll('a[href^="/accounts/edit"],main button,main [role="button"]')).find(a=>path(a)==='/accounts/edit'||/^(edit profile|עריכת פרופיל)$/i.test((a.textContent||'').trim()));
    if(!edit)return;
    let anchor=edit;
    for(let i=0;i<7 && anchor.parentElement;i++){
      const rect=anchor.getBoundingClientRect();
      if(rect.width>=innerWidth*.77 && rect.height>=24 && rect.height<95)break;
      anchor=anchor.parentElement;
    }
    const rect=anchor.getBoundingClientRect();
    if(rect.width<innerWidth*.77||rect.height>95||!anchor.parentElement)return;
    const tools=document.createElement('div');tools.id='qg-profile-tools';
    edit.setAttribute('data-qg-edit','');
    {
      const title='Your dashboard',sub='View insights',action='insights';
      const button=document.createElement('button');button.type='button';button.textContent=title;
      const caption=document.createElement('small');caption.textContent=sub;button.appendChild(caption);
      button.addEventListener('click',e=>{e.preventDefault();e.stopPropagation();if(e.isTrusted)bridge.postMessage([action]).catch(()=>{})});
      tools.appendChild(button);
    }
    const settings=document.createElement('button');
    settings.type='button';settings.setAttribute('aria-label','Settings and activity');settings.setAttribute('data-qg-open-settings','');
    settings.innerHTML='<svg width="24" height="24" viewBox="0 0 24 24" stroke="currentColor" stroke-linecap="round" stroke-width="2" fill="none"><path d="M3 5h18M3 12h18M3 19h18"/></svg>';
    settings.addEventListener('click',e=>{if(!e.isTrusted)return;e.preventDefault();e.stopPropagation();bridge.postMessage(['settings']).catch(()=>{})});
    tools.appendChild(settings);
    anchor.parentElement.insertBefore(tools,anchor);
    updateViews();
  }
  // Present the site's own two buttons above the home mask. This preserves
  // the original tap event for WebKit's media picker.
  function prepareCreateMenu(){
    const menu=[...document.querySelectorAll('[role=dialog],[role=menu]')].find(el=>{
      const labels=[...el.querySelectorAll('button,[role=button],[role=menuitem]')].map(n=>(n.innerText||'').trim());
      return (labels.length===2 || el.hasAttribute('data-qg-create-menu')) && labels.some(x=>/^(post|פוסט)$/i.test(x)) && labels.some(x=>/^(story|סטורי|סיפור)$/i.test(x));
    });
    if(!menu || menu.querySelector('[data-qg-reel-action]'))return;
    if(!menu.hasAttribute('data-qg-create-menu'))menu.setAttribute('data-qg-create-menu','');
    const mine=window.quietTarget?.('profile')?.[1]?.replace(/\/+$/,'');
    if(bridge && (!mine || mine==='/quietgram_example')){
      const reel=document.createElement('button');reel.type='button';reel.setAttribute('data-qg-reel-action','');
      reel.style.cssText='border:0;background:transparent;color:inherit;cursor:pointer;gap:13px;justify-content:space-between';
      reel.innerHTML='<span>Reel</span><svg width="21" height="21" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="2.5" y="2.5" width="19" height="19" rx="5"/><path d="M2.5 9h19 M8 3l3.5 6 M15 3l3.5 6"/><path fill="currentColor" stroke="none" d="M10 11.5l6 3.5-6 3.5z"/></svg>';
      reel.addEventListener('click',e=>{
        if(!e.isTrusted)return;
        e.stopPropagation();e.preventDefault();
        bridge.postMessage(['compose-reel']).catch(()=>{});
        document.querySelector('[data-qg-top="create"] a')?.click();
      });
      reel.style.setProperty('display','flex','important');
      reel.style.setProperty('visibility','visible','important');
      reel.style.setProperty('flex-shrink','0','important');
      menu.appendChild(reel);
    }
    if(typeof menu.showPopover==='function' && !menu.hasAttribute('popover')){
      menu.setAttribute('popover','manual');
      try{menu.showPopover()}catch{menu.removeAttribute('popover')}
    }
  }
  function offerNative(slots) {
    if(!bridge)return;
    const visible=slots.filter(s=>s.key!=='skip');
    const names=visible.map(s=>s.key);
    if(!['home','inbox','search','profile'].every(k=>names.includes(k)) ||
       names.includes('other') || new Set(names).size!==names.length ||
       document.querySelector('[role="dialog"][aria-modal="true"]:not([data-qg-create-menu]),dialog[open]') ||
       (location.pathname==='/' && document.querySelector('[role="menu"]:not([data-qg-create-menu]),[role="dialog"]:not([data-qg-create-menu])'))) {
      present([]);return;
    }
    const active=visible.find(s=>s.box.hasAttribute('data-quiet-active'));
    const messages=visible.find(s=>s.key==='inbox').el;
    const unread=!!messages.querySelector('[aria-label*="unread" i],[aria-label*="לא נקראו"],[aria-label*="לא נקראה"]') ||
                 /^(?:[1-9]\d*\+?|[1-9]\d* new messages?)$/i.test((messages.innerText||'').trim());
    const photo=tabPhoto(visible.find(s=>s.key==='profile').el);
    present([active?.key||'',unread?'unread':'',...names,...(photo?['jpeg:'+photo]:[])]);
  }
  if(bridge) {
    window.quietRestoreHome=()=>{
      if(location.pathname!=='/' || signingIn() ||
         document.documentElement.getAttribute('data-qg-clean')!=='home' ||
         document.querySelector('dialog[open],[role="dialog"],[role="menu"],input[type="password"],a[href^="/accounts/login"]'))return false;
      previous='';
      schedule();
      return true;
    };
    window.quietRelease=()=>{dock?.removeAttribute('data-quiet-native');previous='';schedule()};
    window.quietTarget=(key)=>{
      if(!dock?.isConnected || !dock.hasAttribute('data-quiet-native') || signingIn())return [];
      const tabs=navRow(dock)||[];
      const link=k=>tabs.find(s=>s.key===k)?.el;
      return [key,'profile','home','inbox','search'].map(k=>link(k)?path(link(k)):'');
    };
    window.quietSelect=(key)=>{
      if(!dock?.isConnected || !dock.hasAttribute('data-quiet-native') || signingIn() ||
        document.documentElement.hasAttribute('data-qg-lock'))return false;
      const slot=navRow(dock)?.find(s=>s.key===key);
      if(!slot || !['home','new','inbox','search','profile'].includes(key))return false;
      if(key==='home' && location.pathname==='/') {
        window.scrollTo({top:0,behavior:window.matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'});
      } else {
        slot.el.click();
      }
      return true;
    };
    window.addEventListener('pageshow',()=>{previous='';schedule()});
  }

  function clearDock() {
    present([]);
    previous='';
    if(dock)dock.removeAttribute('data-quiet-native');
    if(dock) {
      dock.removeAttribute('data-quiet-dock');
      dock.removeAttribute('data-quiet-fixed');
      for(const child of dock.children) for(const key of ['item','active','skip']) child.removeAttribute('data-quiet-'+key);
    }
    shell?.removeAttribute('data-quiet-shell');
    dock=shell=null;
    document.documentElement?.removeAttribute('data-quiet-home');
    document.documentElement?.removeAttribute('data-quiet-mobile');
  }
  function navRow(row) {
    const slots=[];
    for (const box of row.children) {
      const el=box.matches(control)?box:box.querySelector(control);
      if(!el) continue;
      slots.push({box,el,key:kind(el)});
    }
    const keys=slots.map(s=>s.key);
    if(!keys.includes('home') || !keys.includes('search') || !(keys.includes('inbox')||keys.includes('profile'))) return null;
    return slots;
  }
  function restyle() {
    queued=false;
    if(!document.body) return;
    const p=location.pathname.replace(/\/+$/,'') || '/';
    const chat=p.startsWith('/direct/t/'),settings=p.startsWith('/accounts/')&&!signingIn();
    if((chat || settings)&&window.innerWidth<=760&&!style.isConnected)(document.head||document.documentElement).appendChild(style);
    for(const [key,flag] of [['data-qg-chat',chat],['data-qg-settings',settings]]){
      if(document.documentElement.hasAttribute(key)!==flag)document.documentElement.toggleAttribute?.(key,flag);
    }
    if(signingIn() || /^\/(privacy|consent|direct\/t|stories|create)(\/|$)/i.test(p) ||
        document.documentElement.hasAttribute('data-qg-lock') || window.innerWidth>760) {
      if(dock) clearDock();
      return;
    }
    if(!style.isConnected) (document.head||document.documentElement).appendChild(style);
    const login=document.querySelector('a[href^="/accounts/login"],a[href^="https://www.instagram.com/accounts/login"]');
    if(login && path(login)==='/accounts/login') {
      if(dock) clearDock();
      // Only leave the signed-out home splash. No forced redirect on shared posts,
      // registration, password recovery or a real login page.
      if(p==='/' && !openedLogin && !document.querySelector('form,[role="dialog"],input,button[type="submit"]') &&
          document.querySelector('a[href*="/accounts/emailsignup"],a[href*="/accounts/signup"],a[href^="instagram://"],a[href*="app.link/"]')) {
        openedLogin=true;
        try {
          const last=Number(sessionStorage.getItem('quiet.splash')||0);
          if(Date.now()-last<45000) return;
          sessionStorage.setItem('quiet.splash',String(Date.now()));
        } catch { return; }
        location.replace('https://www.instagram.com/accounts/login/');
      }
      return;
    }
    // Find a compact row of actual navigation buttons at the bottom. A post,
    // a suggestion list or a header must never be moved into the tab bar.
    // Reuse the verified dock when its position and controls are unchanged.
    let row=null,slots=null;
    if(dock?.isConnected && dock.children.length>=3 && dock.children.length<=8){
      const r=dock.getBoundingClientRect();
      if(r.width>=window.innerWidth*.70 && r.height>=32 && r.height<=105 &&
         r.top>=window.innerHeight-135 && r.top<window.innerHeight){
        slots=navRow(dock);
        if(slots)row=dock;
      }
    }
    const homes=row?[]:document.querySelectorAll('a[href="/"],a[href="https://www.instagram.com/"],svg[aria-label="Home"],svg[aria-label="בית"],svg[aria-label="דף הבית"]');
    for(const link of homes) {
      const home=link.closest(control);
      if(!home || home.closest('article,[role="dialog"]')) continue;
      let node=home.parentElement;
      for(let depth=0;node&&depth<9&&node!==document.body;depth++,node=node.parentElement) {
        if(node.children.length<3||node.children.length>8) continue;
        const rect=node.getBoundingClientRect();
        if(rect.width<window.innerWidth*.70 || rect.height<32 || rect.height>105 ||
           rect.top<window.innerHeight-135 || rect.top>=window.innerHeight) continue;
        slots=navRow(node);
        if(slots){row=node;break}
      }
      if(row)break;
    }
    if(!row) {if(dock)clearDock(); return;}
    if(dock!==row) {
      if(dock)clearDock();
      dock=row;
      const pos=getComputedStyle(row).position;
      row.setAttribute('data-quiet-dock','');
      row.toggleAttribute('data-quiet-fixed',pos==='fixed'||pos==='absolute');
      const parent=row.parentElement;
      if(parent && parent!==document.body && parent.getBoundingClientRect().height<=110) {
        shell=parent; shell.setAttribute('data-quiet-shell','');
      }
      document.documentElement.setAttribute('data-quiet-mobile','');
    }
    for(const {box,el,key} of slots) {
      box.toggleAttribute('data-quiet-skip',key==='skip');
      if(key==='skip'){box.removeAttribute('data-quiet-item');continue}
      if(box.getAttribute('data-quiet-item')!==key)box.setAttribute('data-quiet-item',key);
      const active=el.getAttribute('aria-current')==='page' || (path(el)===p && key!=='other') ||
        (key==='profile' && p==='/quietgram_example/reels' && path(el)==='/quietgram_example') || (key==='home' && p==='/') || (key==='inbox' && /^\/direct/.test(p)) ||
        (key==='search' && /^\/(explore|search)/.test(p));
      box.toggleAttribute('data-quiet-active',active);
    }
    document.documentElement.toggleAttribute('data-quiet-home',p==='/');
    const type=/^\/direct(?:\/inbox)?$/.test(p)?'inbox':/^\/[\w.]+(?:\/reels)?$/.test(p)&&!/^\/(explore|search|accounts|create|stories|direct|notifications|activity|reels?)$/.test(p)?'profile':'other';
    if(document.documentElement.getAttribute?.('data-qg-type')!==type)document.documentElement.setAttribute?.('data-qg-type',type);
    if(p==='/')prepareCreateMenu();
    offerNative(slots);
    creatorTools(slots);
    if(p==='/' && (!topRow?.isConnected || !tray?.isConnected || lastWidth!==window.innerWidth || topRow.querySelectorAll('[data-qg-top]').length!==3))decorateHome();
    if(p==='/' && tray?.isConnected) {
      refreshAddTile();
      const me=slots.find(slot=>slot.key==='profile')?.el;
      const name=me?path(me).toLowerCase().slice(1):'';
      const mine=Array.from(tray.querySelectorAll('button,[role="button"],a')).find(el=>{
        if(typeof el.getAttribute!=='function')return false;
        const label=((el.getAttribute('aria-label')||'')+' '+(el.innerText||'')).trim();
        return /^(your story|add to your story|הסטורי שלך|הסטורי שלי|הוספה לסטורי)(\s|$)/i.test(label) ||
          (name && path(el).toLowerCase().split('/').slice(1,3).join('/')==='stories/'+name);
      });
      for(const old of tray.querySelectorAll('[data-qg-own-story]'))if(old!==mine)old.removeAttribute?.('data-qg-own-story');
      if(mine && !mine.hasAttribute('data-qg-own-story'))mine.setAttribute('data-qg-own-story','');
    }
    for(const el of document.querySelectorAll('header a,nav a,a[href^="instagram://"],a[href*="app.link/"]')) {
      if(/^(open (in )?(the )?(instagram|app)( app)?|פתיחת אינסטגרם|פתיחה באפליקציה|פתיחה ביישום)$/i.test(el.textContent.trim()))
        el.setAttribute('data-quiet-promo','');
    }
  }
  function schedule() {
    if(queued)return;
    queued=true;
    window.requestAnimationFrame(restyle);
  }
  document.addEventListener('load', e=>{
    if(e.target?.tagName==='IMG' && (dock?.contains(e.target)||tray?.contains(e.target)||e.target.closest?.('[data-qg-grid]')))schedule();
  },true);
  new MutationObserver(schedule).observe(document,{childList:true,subtree:true,attributes:true,attributeFilter:['aria-current','href']});
  for(const event of ['pageshow','popstate','resize','quiet-location'])window.addEventListener(event,schedule);
  schedule();
})();

  }
})();
