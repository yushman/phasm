import type { PhasmContext } from "./phasm.js";

type LogLevel = "V" | "D" | "I" | "W" | "E" | "F";

interface AdbDevice {
  serial: string;
  state: string;
  model: string | null;
}

interface LogEntry {
  id: number;
  raw: string;
  timestamp: string;
  pid: string;
  tid: string;
  level: LogLevel;
  tag: string;
  message: string;
  isContinuation: boolean;
}

interface SearchMatcher {
  valid: boolean;
  test(entry: LogEntry): boolean;
}

const MAX_ENTRIES = 5000;
const LEVEL_RANK: Record<LogLevel, number> = {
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

function mustGetElement<T extends HTMLElement>(id: string): T {
  const el = document.getElementById(id);
  if (!el) {
    throw new Error(`Missing required element #${id}`);
  }
  return el as T;
}

const deviceSelect = mustGetElement<HTMLSelectElement>("device-select");
const refreshBtn = mustGetElement<HTMLButtonElement>("refresh-btn");
const toggleStreamBtn = mustGetElement<HTMLButtonElement>("toggle-stream-btn");
const pauseBtn = mustGetElement<HTMLButtonElement>("pause-btn");
const clearBtn = mustGetElement<HTMLButtonElement>("clear-btn");
const statusBadge = mustGetElement<HTMLSpanElement>("status-badge");
const statusText = mustGetElement<HTMLSpanElement>("status-text");
const levelPills = mustGetElement<HTMLDivElement>("level-pills");
const searchInput = mustGetElement<HTMLInputElement>("search-input");
const regexErrorEl = mustGetElement<HTMLSpanElement>("regex-error");
const autoScrollToggle = mustGetElement<HTMLInputElement>("autoscroll-toggle");
const lineCountEl = mustGetElement<HTMLSpanElement>("line-count");
const sendSelectedBtn = mustGetElement<HTMLButtonElement>("send-selected-btn");
const errorBanner = mustGetElement<HTMLDivElement>("error-banner");
const errorBannerText = mustGetElement<HTMLSpanElement>("error-banner-text");
const errorBannerRetry = mustGetElement<HTMLButtonElement>("error-banner-retry");
const logViewport = mustGetElement<HTMLElement>("log-viewport");
const emptyState = mustGetElement<HTMLDivElement>("empty-state");
const emptyTitle = mustGetElement<HTMLDivElement>("empty-title");
const emptySubtitle = mustGetElement<HTMLDivElement>("empty-subtitle");
const logList = mustGetElement<HTMLDivElement>("log-list");
const toastEl = mustGetElement<HTMLDivElement>("toast");

let context: PhasmContext | null = null;
let devices: AdbDevice[] = [];
let activePid: string | null = null;
let unsubscribeOutput: (() => void) | null = null;
let unsubscribeExit: (() => void) | null = null;
let isPaused = false;
let autoScroll = true;
let minLevel: LogLevel = "V";
let searchMatcher: SearchMatcher = { valid: true, test: () => true };

let nextEntryId = 1;
let entries: LogEntry[] = [];
let lastParsedEntry: LogEntry | null = null;
let pausedQueue: LogEntry[] = [];
let pendingRenderQueue: LogEntry[] = [];
let rafHandle: number | null = null;
let lineRemainders: Record<"stdout" | "stderr", string> = {
  stdout: "",
  stderr: "",
};

const selectedIds = new Set<number>();
let lastSelectedId: number | null = null;
let toastTimer: number | null = null;

// Cached workspace file index (basename -> workspace-relative paths)
let fileIndexRoot: string | null = null;
let fileIndexMap: Map<string, string[]> | null = null;
let fileIndexPromise: Promise<Map<string, string[]>> | null = null;

function setStatus(
  state: "idle" | "streaming" | "paused" | "error",
  label: string
): void {
  statusBadge.dataset.state = state;
  statusText.textContent = label;
}

function showError(message: string): void {
  errorBannerText.textContent = message;
  errorBanner.hidden = false;
}

function clearError(): void {
  errorBanner.hidden = true;
  errorBannerText.textContent = "";
}

function showToast(message: string): void {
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

function normalizeLevel(raw: string): LogLevel {
  if (raw === "A") return "F";
  if (raw === "V" || raw === "D" || raw === "I" || raw === "W" || raw === "E" || raw === "F") {
    return raw;
  }
  return "I";
}

function parseLogLine(rawLine: string, stream: "stdout" | "stderr"): LogEntry {
  const match = THREADTIME_RE.exec(rawLine);
  if (match) {
    const level = normalizeLevel(match[4]);
    const entry: LogEntry = {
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

function buildSearchMatcher(rawQuery: string): SearchMatcher {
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
          test(entry: LogEntry): boolean {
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
    test(entry: LogEntry): boolean {
      return (
        entry.tag.toLowerCase().includes(needle) ||
        entry.message.toLowerCase().includes(needle) ||
        entry.pid.includes(needle)
      );
    },
  };
}

function matchesFilters(entry: LogEntry): boolean {
  if (LEVEL_RANK[entry.level] < LEVEL_RANK[minLevel]) {
    return false;
  }
  return searchMatcher.test(entry);
}

function updateSelectionUI(): void {
  const count = selectedIds.size;
  sendSelectedBtn.disabled = count === 0;
  sendSelectedBtn.textContent =
    count > 0 ? `Send to Agent (${count})` : "Send to Agent";
}

function updateLineCount(): void {
  const visible = logList.childElementCount;
  const total = entries.length;
  lineCountEl.textContent =
    visible === total
      ? `${total} line${total === 1 ? "" : "s"}`
      : `${visible} / ${total} lines`;
  emptyState.hidden = total > 0;
}

function updateStreamControls(): void {
  const running = activePid !== null;
  const hasReadyDevice = getSelectedDevice()?.state === "device";

  toggleStreamBtn.textContent = running ? "Stop" : "Start";
  toggleStreamBtn.classList.toggle("btn-primary", !running);
  toggleStreamBtn.classList.toggle("btn-danger", running);
  toggleStreamBtn.disabled = !running && !hasReadyDevice;

  pauseBtn.disabled = !running;
  pauseBtn.textContent = isPaused ? "Resume" : "Pause";
}

function getSelectedDevice(): AdbDevice | null {
  const serial = deviceSelect.value;
  return devices.find((d) => d.serial === serial) ?? null;
}

function parseAdbDevices(stdout: string): AdbDevice[] {
  const parsed: AdbDevice[] = [];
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

async function refreshDevices(autoStartIfIdle = false): Promise<void> {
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

function renderDeviceOptions(preferredSerial?: string): void {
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

function teardownProcessListeners(): void {
  if (unsubscribeOutput) {
    unsubscribeOutput();
    unsubscribeOutput = null;
  }
  if (unsubscribeExit) {
    unsubscribeExit();
    unsubscribeExit = null;
  }
}

async function stopLogcat(): Promise<void> {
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

async function startLogcat(): Promise<void> {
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

function handleProcessChunk(stream: "stdout" | "stderr", chunk: string): void {
  const combined = lineRemainders[stream] + chunk;
  const lines = combined.split(/\r?\n/);
  lineRemainders[stream] = lines.pop() ?? "";

  const newEntries: LogEntry[] = [];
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

function ingestEntries(newEntries: LogEntry[]): void {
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
        const first = logList.firstElementChild as HTMLElement;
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

function scheduleFlush(): void {
  if (rafHandle !== null) return;
  rafHandle = window.requestAnimationFrame(() => {
    rafHandle = null;
    flushPendingRender();
  });
}

function flushPendingRender(): void {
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

function rerenderAll(): void {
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

function renderMessageWithStackLinks(container: HTMLElement, message: string): void {
  STACK_LINK_RE.lastIndex = 0;
  let lastIndex = 0;
  let match: RegExpExecArray | null;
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

function createLogRowElement(entry: LogEntry): HTMLDivElement {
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

function handleRowClick(entryId: number, event: MouseEvent): void {
  if (event.shiftKey && lastSelectedId !== null) {
    const visibleIds = Array.from(logList.children).map((el) =>
      Number((el as HTMLElement).dataset.id)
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

function syncRowSelectionClasses(): void {
  for (const child of Array.from(logList.children)) {
    const el = child as HTMLElement;
    const id = Number(el.dataset.id);
    el.classList.toggle("selected", selectedIds.has(id));
  }
}

async function sendSnippetToAgent(lines: string[]): Promise<void> {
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

async function sendEntryBlockToAgent(entryId: number): Promise<void> {
  const index = entries.findIndex((e) => e.id === entryId);
  if (index === -1) return;

  const block: string[] = [entries[index].raw];
  for (let i = index + 1; i < entries.length; i++) {
    if (!entries[i].isContinuation) break;
    block.push(entries[i].raw);
  }
  await sendSnippetToAgent(block);
}

async function sendSelectedToAgent(): Promise<void> {
  if (selectedIds.size === 0) return;
  const lines = entries.filter((e) => selectedIds.has(e.id)).map((e) => e.raw);
  await sendSnippetToAgent(lines);
}

function invalidateFileIndex(): void {
  fileIndexRoot = null;
  fileIndexMap = null;
  fileIndexPromise = null;
}

async function getWorkspaceFileIndex(): Promise<Map<string, string[]>> {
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
    const map = new Map<string, string[]>();
    let rawPaths: string[] = [];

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

async function openStacktraceLocation(
  fileName: string,
  line: number,
  packageHint: string | null
): Promise<void> {
  const index = await getWorkspaceFileIndex();
  const candidates = index.get(fileName);
  if (!candidates || candidates.length === 0) {
    showToast(`File not found in workspace: ${fileName}`);
    return;
  }

  let targetPath: string;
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

function clearLogs(): void {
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

function wireEvents(): void {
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
    const target = (event.target as HTMLElement).closest<HTMLButtonElement>(".pill");
    if (!target || !target.dataset.level) return;
    minLevel = normalizeLevel(target.dataset.level);
    for (const pill of Array.from(levelPills.querySelectorAll<HTMLButtonElement>(".pill"))) {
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

async function init(): Promise<void> {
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
