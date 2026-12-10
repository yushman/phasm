const MAX_ENTRIES = 5000;
const LEVEL_RANK = {
  V: 0,
  D: 1,
  I: 2,
  W: 3,
  E: 4,
  F: 5,
};

const THREADTIME_RE =
  /^(\d{2}-\d{2}\s+\d{2}:\d{2}:\d{2}\.\d{3})\s+(\d+)\s+(\d+)\s+([VDIWEFA])\s+(.*?):\s?(.*)$/;
const STACK_LINK_RE =
  /\(([A-Za-z0-9_$]+\.(?:kt|kts|java|groovy|xml|cpp|cc|c|h|hpp)):(\d+)\)/g;
const PACKAGE_HINT_RE = /\bat\s+([A-Za-z0-9_.$]+)\.[A-Za-z0-9_$<>]+\(/;

function mustGetElement(id) {
  const el = document.getElementById(id);
  if (!el) {
    throw new Error(`Missing required element #${id}`);
  }
  return el;
}

const deviceSelect = mustGetElement("device-select");
const refreshBtn = mustGetElement("refresh-btn");
const toggleStreamBtn = mustGetElement("toggle-stream-btn");
const pauseBtn = mustGetElement("pause-btn");
const clearBtn = mustGetElement("clear-btn");
const statusBadge = mustGetElement("status-badge");
const statusText = mustGetElement("status-text");
const levelPills = mustGetElement("level-pills");
const searchInput = mustGetElement("search-input");
const regexErrorEl = mustGetElement("regex-error");
const autoScrollToggle = mustGetElement("autoscroll-toggle");
const lineCountEl = mustGetElement("line-count");
const sendSelectedBtn = mustGetElement("send-selected-btn");
const errorBanner = mustGetElement("error-banner");
const errorBannerText = mustGetElement("error-banner-text");
const errorBannerRetry = mustGetElement("error-banner-retry");
const logViewport = mustGetElement("log-viewport");
const emptyState = mustGetElement("empty-state");
const emptyTitle = mustGetElement("empty-title");
const emptySubtitle = mustGetElement("empty-subtitle");
const logList = mustGetElement("log-list");
const toastEl = mustGetElement("toast");

let context = null;
let devices = [];
let activePid = null;
let unsubscribeOutput = null;
let unsubscribeExit = null;
let isPaused = false;
let autoScroll = true;
let minLevel = "V";
let searchMatcher = { valid: true, test: () => true };

let nextEntryId = 1;
let entries = [];
let lastParsedEntry = null;
let pausedQueue = [];
let pendingRenderQueue = [];
let rafHandle = null;
let lineRemainders = {
  stdout: "",
  stderr: "",
};

const selectedIds = new Set();
let lastSelectedId = null;
let toastTimer = null;

// Cached workspace file index (basename -> workspace-relative paths)
let fileIndexRoot = null;
let fileIndexMap = null;
let fileIndexPromise = null;

function setStatus(state, label) {
  statusBadge.dataset.state = state;
  statusText.textContent = label;
}

function showError(message) {
  errorBannerText.textContent = message;
  errorBanner.hidden = false;
}

function clearError() {
  errorBanner.hidden = true;
  errorBannerText.textContent = "";
}

function showToast(message) {
  toastEl.textContent = message;
  toastEl.hidden = false;
  if (toastTimer !== null) {
    window.clearTimeout(toastTimer);
  }
  toastTimer = window.setTimeout(() => {
    toastEl.hidden = true;
    toastTimer = null;
  }, 2400);
}

function normalizeLevel(raw) {
  if (raw === "A") return "F";
  if (raw === "V" || raw === "D" || raw === "I" || raw === "W" || raw === "E" || raw === "F") {
    return raw;
  }
  return "I";
}

function parseLogLine(rawLine, stream) {
  const match = THREADTIME_RE.exec(rawLine);
  if (match) {
    const level = normalizeLevel(match[4]);
    const entry = {
      id: nextEntryId++,
      raw: rawLine,
      timestamp: match[1],
      pid: match[2],
      tid: match[3],
      level,
      tag: match[5].trim(),
      message: match[6],
      isContinuation: false,
    };
    lastParsedEntry = entry;
    return entry;
  }

  const isSeparator = rawLine.startsWith("--------- ");
  const inherited =
    stream === "stdout" && !isSeparator && lastParsedEntry
      ? lastParsedEntry
      : null;
  return {
    id: nextEntryId++,
    raw: rawLine,
    timestamp: inherited ? inherited.timestamp : "",
    pid: inherited ? inherited.pid : "",
    tid: inherited ? inherited.tid : "",
    level: stream === "stderr" ? "E" : inherited ? inherited.level : "I",
    tag: inherited ? inherited.tag : stream === "stderr" ? "adb" : "",
    message: rawLine,
    isContinuation: true,
  };
}

function buildSearchMatcher(rawQuery) {
  const query = rawQuery.trim();
  if (!query) {
    return { valid: true, test: () => true };
  }

  if (query.startsWith("/") && query.length > 1) {
    const lastSlash = query.lastIndexOf("/");
    if (lastSlash > 0) {
      const pattern = query.slice(1, lastSlash);
      const rawFlags = query.slice(lastSlash + 1) || "i";
      const flags = rawFlags.replace(/[gy]/g, "");
      try {
        const regex = new RegExp(pattern, flags);
        return {
          valid: true,
          test(entry) {
            return (
              regex.test(entry.tag) ||
              regex.test(entry.message) ||
              regex.test(entry.pid)
            );
          },
        };
      } catch {
        return { valid: false, test: () => true };
      }
    }
  }

  const needle = query.toLowerCase();
  return {
    valid: true,
    test(entry) {
      return (
        entry.tag.toLowerCase().includes(needle) ||
        entry.message.toLowerCase().includes(needle) ||
        entry.pid.includes(needle)
      );
    },
  };
}

function matchesFilters(entry) {
  if (LEVEL_RANK[entry.level] < LEVEL_RANK[minLevel]) {
    return false;
  }
  return searchMatcher.test(entry);
}

function updateSelectionUI() {
  const count = selectedIds.size;
  sendSelectedBtn.disabled = count === 0;
  sendSelectedBtn.textContent =
    count > 0 ? `Send to Agent (${count})` : "Send to Agent";
}

function updateLineCount() {
  const visible = logList.childElementCount;
  const total = entries.length;
  lineCountEl.textContent =
    visible === total
      ? `${total} line${total === 1 ? "" : "s"}`
      : `${visible} / ${total} lines`;
  emptyState.hidden = total > 0;
}

function updateStreamControls() {
  const running = activePid !== null;
  const hasReadyDevice = getSelectedDevice()?.state === "device";

  toggleStreamBtn.textContent = running ? "Stop" : "Start";
  toggleStreamBtn.classList.toggle("btn-primary", !running);
  toggleStreamBtn.classList.toggle("btn-danger", running);
  toggleStreamBtn.disabled = !running && !hasReadyDevice;

  pauseBtn.disabled = !running;
  pauseBtn.textContent = isPaused ? "Resume" : "Pause";
}

function getSelectedDevice() {
  const serial = deviceSelect.value;
  return devices.find((d) => d.serial === serial) ?? null;
}

function parseAdbDevices(stdout) {
  const parsed = [];
  for (const rawLine of stdout.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith("List of devices") || line.startsWith("*")) {
      continue;
    }
    const parts = line.split(/\s+/);
    if (parts.length < 2) continue;
    const serial = parts[0];
    const state = parts[1];
    const modelToken = parts.find((p) => p.startsWith("model:"));
    const model = modelToken
      ? modelToken.slice("model:".length).replace(/_/g, " ")
      : null;
    parsed.push({ serial, state, model });
  }
  return parsed;
}

async function refreshDevices(autoStartIfIdle = false) {
  refreshBtn.disabled = true;
  clearError();

  try {
    const result = await window.phasm.exec("adb", ["devices", "-l"]);
    if (result.exitCode !== 0) {
      const msg = result.stderr.trim() || `adb exited with code ${result.exitCode}`;
      showError(msg);
      setStatus("error", "adb error");
      devices = [];
      renderDeviceOptions();
      return;
    }

    const previousSerial = deviceSelect.value;
    devices = parseAdbDevices(result.stdout);
    renderDeviceOptions(previousSerial);

    if (devices.length === 0) {
      emptyTitle.textContent = "No Android devices connected";
      emptySubtitle.textContent =
        "Connect a device via USB (with USB debugging enabled) or launch an emulator, then click Refresh.";
      if (!activePid) {
        setStatus("idle", "No devices");
      }
    } else {
      emptyTitle.textContent = "Ready to stream";
      emptySubtitle.textContent =
        "Click Start to stream live logs from the selected device.";
      if (autoStartIfIdle && !activePid && getSelectedDevice()?.state === "device") {
        await startLogcat();
      }
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    showError(
      message.includes("not found")
        ? 'adb was not found in PATH. Install Android Platform Tools and ensure "adb" is available.'
        : `Failed to run adb: ${message}`
    );
    setStatus("error", "adb missing");
    devices = [];
    renderDeviceOptions();
    emptyTitle.textContent = "adb not available";
    emptySubtitle.textContent =
      "Install Android SDK Platform-Tools so adb is on your PATH, then click Retry.";
  } finally {
    refreshBtn.disabled = false;
    updateStreamControls();
  }
}

function renderDeviceOptions(preferredSerial) {
  deviceSelect.innerHTML = "";
  if (devices.length === 0) {
    const opt = document.createElement("option");
    opt.value = "";
    opt.textContent = "No devices found";
    deviceSelect.appendChild(opt);
    deviceSelect.disabled = true;
    return;
  }

  deviceSelect.disabled = false;
  for (const device of devices) {
    const opt = document.createElement("option");
    opt.value = device.serial;
    const label = device.model
      ? `${device.model} (${device.serial})`
      : device.serial;
    opt.textContent =
      device.state === "device" ? label : `${label} [${device.state}]`;
    deviceSelect.appendChild(opt);
  }

  if (preferredSerial && devices.some((d) => d.serial === preferredSerial)) {
    deviceSelect.value = preferredSerial;
  } else {
    const ready = devices.find((d) => d.state === "device");
    deviceSelect.value = ready ? ready.serial : devices[0].serial;
  }
}

function teardownProcessListeners() {
  if (unsubscribeOutput) {
    unsubscribeOutput();
    unsubscribeOutput = null;
  }
  if (unsubscribeExit) {
    unsubscribeExit();
    unsubscribeExit = null;
  }
}

async function stopLogcat() {
  const pid = activePid;
  activePid = null;
  isPaused = false;
  pausedQueue = [];
  lineRemainders = { stdout: "", stderr: "" };
  teardownProcessListeners();

  if (pid) {
    try {
      await window.phasm.kill(pid);
    } catch {
      // Process may have already exited.
    }
  }

  setStatus("idle", "Idle");
  updateStreamControls();
}

async function startLogcat() {
  const device = getSelectedDevice();
  if (!device || device.state !== "device") {
    showError("Select an authorized Android device before starting logcat.");
    return;
  }

  await stopLogcat();
  clearError();
  lineRemainders = { stdout: "", stderr: "" };

  try {
    const { pid } = await window.phasm.spawn("adb", [
      "-s",
      device.serial,
      "logcat",
      "-v",
      "threadtime",
    ]);
    activePid = pid;
    isPaused = false;

    unsubscribeOutput = window.phasm.onProcessOutput(pid, (event) => {
      if (activePid !== pid) return;
      handleProcessChunk(event.stream, event.data);
    });

    unsubscribeExit = window.phasm.onProcessExit(pid, (event) => {
      if (activePid !== pid) return;
      activePid = null;
      isPaused = false;
      teardownProcessListeners();
      if (event.exitCode !== 0) {
        setStatus("error", `Exited (${event.exitCode})`);
      } else {
        setStatus("idle", "Stopped");
      }
      updateStreamControls();
    });

    setStatus("streaming", `Streaming · ${device.model ?? device.serial}`);
    updateStreamControls();
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    showError(`Failed to start logcat: ${message}`);
    setStatus("error", "Start failed");
    updateStreamControls();
  }
}

function handleProcessChunk(stream, chunk) {
  const combined = lineRemainders[stream] + chunk;
  const lines = combined.split(/\r?\n/);
  lineRemainders[stream] = lines.pop() ?? "";

  const newEntries = [];
  for (const line of lines) {
    if (line.length === 0) continue;
    newEntries.push(parseLogLine(line, stream));
  }
  if (newEntries.length === 0) return;

  if (isPaused) {
    pausedQueue.push(...newEntries);
    if (pausedQueue.length > MAX_ENTRIES) {
      pausedQueue.splice(0, pausedQueue.length - MAX_ENTRIES);
    }
    setStatus("paused", `Paused (${pausedQueue.length} queued)`);
    return;
  }

  ingestEntries(newEntries);
}

function ingestEntries(newEntries) {
  entries.push(...newEntries);
  if (entries.length > MAX_ENTRIES) {
    const overflow = entries.length - MAX_ENTRIES;
    const removed = entries.splice(0, overflow);
    const maxRemovedId = removed[removed.length - 1]?.id ?? -1;
    let selectionChanged = false;
    for (const item of removed) {
      if (selectedIds.delete(item.id)) {
        selectionChanged = true;
      }
    }
    if (selectionChanged) {
      updateSelectionUI();
    }
    if (maxRemovedId >= 0) {
      while (logList.firstElementChild) {
        const first = logList.firstElementChild;
        if (Number(first.dataset.id) <= maxRemovedId) {
          first.remove();
        } else {
          break;
        }
      }
    }
  }

  pendingRenderQueue.push(...newEntries);
  scheduleFlush();
}

function scheduleFlush() {
  if (rafHandle !== null) return;
  rafHandle = window.requestAnimationFrame(() => {
    rafHandle = null;
    flushPendingRender();
  });
}

function flushPendingRender() {
  if (pendingRenderQueue.length === 0) return;
  const batch = pendingRenderQueue;
  pendingRenderQueue = [];

  const fragment = document.createDocumentFragment();
  let appended = 0;
  for (const entry of batch) {
    if (!matchesFilters(entry)) continue;
    fragment.appendChild(createLogRowElement(entry));
    appended++;
  }

  if (appended > 0) {
    logList.appendChild(fragment);
    while (logList.childElementCount > MAX_ENTRIES) {
      const first = logList.firstElementChild;
      if (!first) break;
      first.remove();
    }
    if (autoScroll) {
      logViewport.scrollTop = logViewport.scrollHeight;
    }
  }

  updateLineCount();
}

function rerenderAll() {
  pendingRenderQueue = [];
  logList.innerHTML = "";

  const fragment = document.createDocumentFragment();
  for (const entry of entries) {
    if (!matchesFilters(entry)) continue;
    fragment.appendChild(createLogRowElement(entry));
  }
  logList.appendChild(fragment);
  updateLineCount();

  if (autoScroll) {
    logViewport.scrollTop = logViewport.scrollHeight;
  }
}

function renderMessageWithStackLinks(container, message) {
  STACK_LINK_RE.lastIndex = 0;
  let lastIndex = 0;
  let match;
  const packageMatch = PACKAGE_HINT_RE.exec(message);
  const packageHint = packageMatch ? packageMatch[1] : null;

  while ((match = STACK_LINK_RE.exec(message)) !== null) {
    const fullStart = match.index;
    const fileName = match[1];
    const lineNum = Number.parseInt(match[2], 10);

    if (fullStart > lastIndex) {
      container.appendChild(document.createTextNode(message.slice(lastIndex, fullStart)));
    }
    container.appendChild(document.createTextNode("("));

    const link = document.createElement("button");
    link.type = "button";
    link.className = "stack-link";
    link.textContent = `${fileName}:${lineNum}`;
    link.title = `Open ${fileName} at line ${lineNum}`;
    link.addEventListener("click", (event) => {
      event.stopPropagation();
      void openStacktraceLocation(fileName, lineNum, packageHint);
    });
    container.appendChild(link);
    container.appendChild(document.createTextNode(")"));

    lastIndex = fullStart + match[0].length;
  }

  if (lastIndex < message.length) {
    container.appendChild(document.createTextNode(message.slice(lastIndex)));
  }
}

function createLogRowElement(entry) {
  const row = document.createElement("div");
  row.className = entry.isContinuation ? "log-row continuation" : "log-row";
  row.dataset.id = String(entry.id);
  row.dataset.level = entry.level;
  if (selectedIds.has(entry.id)) {
    row.classList.add("selected");
  }

  if (entry.isContinuation) {
    const spacer = document.createElement("span");
    spacer.className = "col-cont-spacer";
    spacer.textContent = "↳";
    row.appendChild(spacer);
  } else {
    const timeEl = document.createElement("span");
    timeEl.className = "col-time";
    timeEl.textContent = entry.timestamp;

    const pidEl = document.createElement("span");
    pidEl.className = "col-pid";
    pidEl.textContent = `${entry.pid}-${entry.tid}`;

    const levelEl = document.createElement("span");
    levelEl.className = "col-level";
    levelEl.textContent = entry.level;

    const tagEl = document.createElement("span");
    tagEl.className = "col-tag";
    tagEl.textContent = entry.tag;
    tagEl.title = entry.tag;

    row.append(timeEl, pidEl, levelEl, tagEl);
  }

  const msgEl = document.createElement("span");
  msgEl.className = "col-msg";
  renderMessageWithStackLinks(msgEl, entry.message);
  row.appendChild(msgEl);

  const sendBtn = document.createElement("button");
  sendBtn.type = "button";
  sendBtn.className = "row-send-btn";
  sendBtn.textContent = "Send";
  sendBtn.title = "Send this log entry (with stacktrace) to active agent terminal";
  sendBtn.addEventListener("click", (event) => {
    event.stopPropagation();
    void sendEntryBlockToAgent(entry.id);
  });
  row.appendChild(sendBtn);

  row.addEventListener("click", (event) => {
    const selection = window.getSelection();
    if (selection && !selection.isCollapsed) return;
    handleRowClick(entry.id, event);
  });

  return row;
}

function handleRowClick(entryId, event) {
  if (event.shiftKey && lastSelectedId !== null) {
    const visibleIds = Array.from(logList.children).map((el) =>
      Number(el.dataset.id)
    );
    const startIdx = visibleIds.indexOf(lastSelectedId);
    const endIdx = visibleIds.indexOf(entryId);
    if (startIdx !== -1 && endIdx !== -1) {
      const [from, to] = startIdx <= endIdx ? [startIdx, endIdx] : [endIdx, startIdx];
      if (!event.metaKey && !event.ctrlKey) {
        selectedIds.clear();
      }
      for (let i = from; i <= to; i++) {
        selectedIds.add(visibleIds[i]);
      }
    }
  } else if (event.metaKey || event.ctrlKey) {
    if (selectedIds.has(entryId)) {
      selectedIds.delete(entryId);
    } else {
      selectedIds.add(entryId);
    }
    lastSelectedId = entryId;
  } else {
    if (selectedIds.size === 1 && selectedIds.has(entryId)) {
      selectedIds.clear();
      lastSelectedId = null;
    } else {
      selectedIds.clear();
      selectedIds.add(entryId);
      lastSelectedId = entryId;
    }
  }

  syncRowSelectionClasses();
  updateSelectionUI();
}

function syncRowSelectionClasses() {
  for (const child of Array.from(logList.children)) {
    const id = Number(child.dataset.id);
    child.classList.toggle("selected", selectedIds.has(id));
  }
}

async function sendSnippetToAgent(lines) {
  if (lines.length === 0) return;
  const snippet = `\`\`\`log\n${lines.join("\n")}\n\`\`\`\n`;
  try {
    const pasted = await window.phasm.pasteToTerminal(snippet, false);
    if (pasted) {
      showToast(
        `Sent ${lines.length} line${lines.length === 1 ? "" : "s"} to active terminal`
      );
    } else {
      showToast("No active terminal available to paste into");
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    showToast(`Failed to send to terminal: ${message}`);
  }
}

async function sendEntryBlockToAgent(entryId) {
  const index = entries.findIndex((e) => e.id === entryId);
  if (index === -1) return;

  const block = [entries[index].raw];
  for (let i = index + 1; i < entries.length; i++) {
    if (!entries[i].isContinuation) break;
    block.push(entries[i].raw);
  }
  await sendSnippetToAgent(block);
}

async function sendSelectedToAgent() {
  if (selectedIds.size === 0) return;
  const lines = entries.filter((e) => selectedIds.has(e.id)).map((e) => e.raw);
  await sendSnippetToAgent(lines);
}

function invalidateFileIndex() {
  fileIndexRoot = null;
  fileIndexMap = null;
  fileIndexPromise = null;
}

async function getWorkspaceFileIndex() {
  const root = context?.workspaceRoot ?? null;
  if (!root) {
    return new Map();
  }
  if (fileIndexMap && fileIndexRoot === root) {
    return fileIndexMap;
  }
  if (fileIndexPromise && fileIndexRoot === root) {
    return fileIndexPromise;
  }

  fileIndexRoot = root;
  fileIndexPromise = (async () => {
    const map = new Map();
    let rawPaths = [];

    try {
      const gitRes = await window.phasm.exec("git", ["ls-files"], { cwd: root });
      if (gitRes.exitCode === 0 && gitRes.stdout.trim()) {
        rawPaths = gitRes.stdout.split(/\r?\n/);
      }
    } catch {
      // Fall through to find.
    }

    if (rawPaths.length === 0) {
      try {
        const findRes = await window.phasm.exec(
          "find",
          [
            ".",
            "-maxdepth",
            "8",
            "-type",
            "f",
            "(",
            "-name",
            "*.kt",
            "-o",
            "-name",
            "*.kts",
            "-o",
            "-name",
            "*.java",
            "-o",
            "-name",
            "*.xml",
            ")",
          ],
          { cwd: root }
        );
        if (findRes.exitCode === 0) {
          rawPaths = findRes.stdout
            .split(/\r?\n/)
            .map((p) => (p.startsWith("./") ? p.slice(2) : p));
        }
      } catch {
        // Leave map empty.
      }
    }

    for (const relPath of rawPaths) {
      const trimmed = relPath.trim();
      if (!trimmed) continue;
      const slash = trimmed.lastIndexOf("/");
      const base = slash >= 0 ? trimmed.slice(slash + 1) : trimmed;
      const list = map.get(base);
      if (list) {
        list.push(trimmed);
      } else {
        map.set(base, [trimmed]);
      }
    }

    fileIndexMap = map;
    return map;
  })();

  return fileIndexPromise;
}

async function openStacktraceLocation(fileName, line, packageHint) {
  const index = await getWorkspaceFileIndex();
  const candidates = index.get(fileName);
  if (!candidates || candidates.length === 0) {
    showToast(`File not found in workspace: ${fileName}`);
    return;
  }

  let targetPath;
  if (candidates.length === 1 || !packageHint) {
    targetPath = candidates[0];
  } else {
    const packagePath = packageHint
      .split(".")
      .slice(0, -1)
      .join("/");
    const matched = candidates.find((c) => packagePath && c.includes(packagePath));
    targetPath = matched ?? candidates[0];
  }

  try {
    await window.phasm.openFile(targetPath, line);
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    showToast(`Could not open ${fileName}:${line} (${message})`);
  }
}

function clearLogs() {
  entries = [];
  pausedQueue = [];
  pendingRenderQueue = [];
  lastParsedEntry = null;
  selectedIds.clear();
  lastSelectedId = null;
  logList.innerHTML = "";
  updateSelectionUI();
  updateLineCount();
}

function wireEvents() {
  refreshBtn.addEventListener("click", () => {
    void refreshDevices(false);
  });

  errorBannerRetry.addEventListener("click", () => {
    void refreshDevices(false);
  });

  deviceSelect.addEventListener("change", () => {
    updateStreamControls();
    if (activePid !== null) {
      clearLogs();
      void startLogcat();
    }
  });

  toggleStreamBtn.addEventListener("click", () => {
    if (activePid !== null) {
      void stopLogcat();
    } else {
      void startLogcat();
    }
  });

  pauseBtn.addEventListener("click", () => {
    if (activePid === null) return;
    isPaused = !isPaused;
    if (isPaused) {
      setStatus("paused", "Paused");
    } else {
      const device = getSelectedDevice();
      setStatus(
        "streaming",
        `Streaming · ${device?.model ?? device?.serial ?? "device"}`
      );
      if (pausedQueue.length > 0) {
        const queued = pausedQueue;
        pausedQueue = [];
        ingestEntries(queued);
      }
    }
    updateStreamControls();
  });

  clearBtn.addEventListener("click", () => {
    clearLogs();
  });

  levelPills.addEventListener("click", (event) => {
    const target = event.target.closest(".pill");
    if (!target || !target.dataset.level) return;
    minLevel = normalizeLevel(target.dataset.level);
    for (const pill of Array.from(levelPills.querySelectorAll(".pill"))) {
      pill.classList.toggle("active", pill === target);
    }
    rerenderAll();
  });

  searchInput.addEventListener("input", () => {
    const next = buildSearchMatcher(searchInput.value);
    searchInput.classList.toggle("invalid", !next.valid);
    regexErrorEl.hidden = next.valid;
    if (next.valid) {
      searchMatcher = next;
      rerenderAll();
    }
  });

  autoScrollToggle.addEventListener("change", () => {
    autoScroll = autoScrollToggle.checked;
    if (autoScroll) {
      logViewport.scrollTop = logViewport.scrollHeight;
    }
  });

  logViewport.addEventListener("scroll", () => {
    const distanceFromBottom =
      logViewport.scrollHeight - logViewport.scrollTop - logViewport.clientHeight;
    if (distanceFromBottom > 24 && autoScroll) {
      autoScroll = false;
      autoScrollToggle.checked = false;
    } else if (distanceFromBottom <= 4 && !autoScroll) {
      autoScroll = true;
      autoScrollToggle.checked = true;
    }
  });

  sendSelectedBtn.addEventListener("click", () => {
    void sendSelectedToAgent();
  });

  window.addEventListener("beforeunload", () => {
    if (activePid) {
      void window.phasm.kill(activePid);
      activePid = null;
    }
  });
}

async function init() {
  wireEvents();
  updateSelectionUI();
  updateLineCount();
  updateStreamControls();

  if (!window.phasm) {
    showError("window.phasm bridge is not available. Open this view inside Phasm.");
    return;
  }

  context = await window.phasm.getContext();
  window.phasm.onContextChange((nextContext) => {
    const rootChanged = nextContext.workspaceRoot !== context?.workspaceRoot;
    context = nextContext;
    if (rootChanged) {
      invalidateFileIndex();
    }
  });

  await refreshDevices(true);
}

void init();
