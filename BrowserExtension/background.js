// Toolbar button: turns the redirect on or off for every tab.

async function showState() {
  const { enabled = true } = await chrome.storage.local.get("enabled");
  chrome.action.setBadgeText({ text: enabled ? "" : "off" });
  chrome.action.setTitle({ title: `Open YouTube in SmartTube: ${enabled ? "on" : "off"}` });
}

chrome.action.onClicked.addListener(async () => {
  const { enabled = true } = await chrome.storage.local.get("enabled");
  await chrome.storage.local.set({ enabled: !enabled });
  showState();
});
chrome.runtime.onInstalled.addListener(showState);
chrome.runtime.onStartup.addListener(showState);
