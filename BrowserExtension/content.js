// Sends YouTube video pages to the SmartTube app.
//
// youtu.be links need no rule of their own: they redirect to youtube.com/watch.
// The app's own "Open in Browser" adds #browser, which keeps that video in the browser.

(() => {
  const BYPASS = "smarttube-watch-in-browser";

  function videoID(url) {
    if (!/^(www\.|m\.)?youtube\.com$/.test(url.hostname)) return null;
    const id =
      url.pathname === "/watch"
        ? url.searchParams.get("v")
        : url.pathname.match(/^\/(?:shorts|live)\/([^/]+)/)?.[1];
    return /^[A-Za-z0-9_-]{11}$/.test(id ?? "") ? id : null;
  }

  const isEnabled = async () => (await chrome.storage.local.get("enabled")).enabled !== false;
  const openInApp = (id) => location.assign(`smarttube://video/${id}`);

  function showHandoffPage(id) {
    window.stop(); // Keeps the page from loading any further and playing sound.
    const body = document.createElement("body");
    body.style.cssText =
      "margin:0;height:100vh;display:flex;flex-direction:column;align-items:center;justify-content:center;" +
      "gap:16px;font:16px -apple-system,system-ui,sans-serif;color-scheme:light dark;background:Canvas;color:CanvasText";
    const text = document.createElement("p");
    text.textContent = "Opened in SmartTube";
    text.style.margin = "0";
    const button = (label, action) => {
      const element = document.createElement("button");
      element.textContent = label;
      element.style.cssText = "font:inherit;padding:6px 14px";
      element.addEventListener("click", action);
      return element;
    };
    body.append(
      text,
      button("Open again", () => openInApp(id)),
      button("Watch in browser", () => {
        sessionStorage.setItem(BYPASS, id);
        location.reload();
      })
    );
    const head = document.createElement("head");
    const title = document.createElement("title");
    title.textContent = "Opened in SmartTube";
    head.append(title);
    document.documentElement.replaceChildren(head, body);
  }

  async function handlePageLoad() {
    const id = videoID(new URL(location.href));
    if (!id) return;
    if (location.hash === "#browser") sessionStorage.setItem(BYPASS, id);
    if (sessionStorage.getItem(BYPASS) === id || !(await isEnabled())) return;
    showHandoffPage(id);
    openInApp(id);
  }

  // Clicks inside YouTube change the page without loading a new one.
  let enabled = true;
  isEnabled().then((value) => (enabled = value));
  chrome.storage.onChanged.addListener((changes) => {
    if (changes.enabled) enabled = changes.enabled.newValue !== false;
  });
  document.addEventListener(
    "click",
    (event) => {
      if (!enabled || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey) return;
      const link = event.composedPath().find((node) => node instanceof HTMLAnchorElement && node.href);
      const id = link && videoID(new URL(link.href));
      // Chapter and timestamp links on the page being watched stay on the page.
      if (!id || id === videoID(new URL(location.href))) return;
      event.preventDefault();
      event.stopImmediatePropagation();
      openInApp(id);
    },
    true
  );

  handlePageLoad();
})();
