const statusEl = document.getElementById("status");
const radiusEl = document.getElementById("radius");
const radiusValEl = document.getElementById("radiusVal");
const triggerBtn = document.getElementById("trigger");

function withActiveTab(fn) {
  chrome.tabs.query({ active: true, currentWindow: true }, (tabs) => {
    if (tabs[0]?.id != null) fn(tabs[0].id);
  });
}

withActiveTab((tabId) => {
  chrome.tabs.sendMessage(tabId, { type: "getStatus" }, (res) => {
    if (chrome.runtime.lastError || !res) {
      statusEl.textContent = "Reload Tab";
      return;
    }
    if (res.wsConnected) {
      statusEl.textContent = "Gaze.app Live";
      statusEl.classList.add("live");
    } else {
      statusEl.textContent = "Standalone";
    }
    if (res.spotlightRadius) {
      radiusEl.value = String(res.spotlightRadius);
      radiusValEl.textContent = `${res.spotlightRadius} px`;
    }
  });
});

radiusEl.addEventListener("input", () => {
  const val = Number(radiusEl.value);
  radiusValEl.textContent = `${val} px`;
  withActiveTab((tabId) => {
    chrome.tabs.sendMessage(tabId, { type: "setRadius", radius: val });
  });
});

triggerBtn.addEventListener("click", () => {
  withActiveTab((tabId) => {
    chrome.tabs.sendMessage(tabId, { type: "testHints" }, () => {
      window.close();
    });
  });
});
