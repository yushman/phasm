import Foundation

public enum MarkdownLinkNavigationPolicy: Equatable, Sendable {
    case openExternal(URL)
    case allowInPage
    case ignore
}

@MainActor
public final class MarkdownPreviewPipeline {
    public enum ContentKind: Equatable, Sendable {
        case markdown
        case mermaid
    }

    public struct RenderRequest: Equatable, Sendable {
        public let kind: ContentKind
        public let content: String
        public let baseURL: URL?
        public let isDark: Bool
        public let palette: PhasmColorPalette?

        public init(
            kind: ContentKind,
            content: String,
            baseURL: URL?,
            isDark: Bool,
            palette: PhasmColorPalette?
        ) {
            self.kind = kind
            self.content = content
            self.baseURL = baseURL
            self.isDark = isDark
            self.palette = palette
        }
    }

    public struct RenderOutput: Equatable, Sendable {
        public let html: String
        public let baseURL: URL?
        public let hasMermaid: Bool
        public let isDark: Bool
        public let palette: PhasmColorPalette?

        public init(
            html: String,
            baseURL: URL?,
            hasMermaid: Bool,
            isDark: Bool,
            palette: PhasmColorPalette?
        ) {
            self.html = html
            self.baseURL = baseURL
            self.hasMermaid = hasMermaid
            self.isDark = isDark
            self.palette = palette
        }
    }

    public private(set) var lastRenderRequest: RenderRequest?
    public private(set) var lastRenderedHTML: String?
    public private(set) var lastBaseURL: URL?
    public private(set) var renderGeneration: UInt64 = 0
    public private(set) var currentHTMLHasMermaid = false
    public private(set) var currentIsDark = true
    public private(set) var currentPalette: PhasmColorPalette?

    nonisolated(unsafe) private var renderTask: Task<Void, Never>?

    public init() {}

    deinit {
        renderTask?.cancel()
    }

    public func cancel() {
        renderTask?.cancel()
        renderTask = nil
        renderGeneration &+= 1
    }

    public func waitForPendingRender() async {
        await renderTask?.value
    }

    @discardableResult
    public func scheduleRender(
        kind: ContentKind,
        content: String,
        baseURL: URL?,
        isDark: Bool,
        palette: PhasmColorPalette?,
        onRendered: @escaping @MainActor (RenderOutput) -> Void
    ) -> Bool {
        let resolvedBase = baseURL?.deletingLastPathComponent()
        let request = RenderRequest(
            kind: kind,
            content: content,
            baseURL: resolvedBase,
            isDark: isDark,
            palette: palette
        )
        if request == lastRenderRequest {
            return false
        }
        lastRenderRequest = request

        renderTask?.cancel()
        renderGeneration &+= 1
        let generation = renderGeneration

        renderTask = Task { [weak self] in
            let html = await Task.detached(priority: .userInitiated) {
                switch kind {
                case .markdown:
                    MarkdownRenderer.renderDocumentHTML(from: content, isDark: isDark, palette: palette)
                case .mermaid:
                    MarkdownRenderer.renderMermaidDocumentHTML(from: content, isDark: isDark, palette: palette)
                }
            }.value
            guard let self, !Task.isCancelled, self.renderGeneration == generation else { return }
            self.renderTask = nil
            if html == self.lastRenderedHTML && resolvedBase == self.lastBaseURL {
                return
            }
            let hasMermaid = html.contains(#"class="mermaid-block""#)
            self.lastRenderedHTML = html
            self.lastBaseURL = resolvedBase
            self.currentHTMLHasMermaid = hasMermaid
            self.currentIsDark = isDark
            self.currentPalette = palette
            onRendered(
                RenderOutput(
                    html: html,
                    baseURL: resolvedBase,
                    hasMermaid: hasMermaid,
                    isDark: isDark,
                    palette: palette
                )
            )
        }
        return true
    }

    public nonisolated static func linkNavigationPolicy(
        isLinkActivated: Bool,
        url: URL?
    ) -> MarkdownLinkNavigationPolicy {
        guard isLinkActivated, let url else {
            return .allowInPage
        }
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "mailto" {
            return .openExternal(url)
        }
        if url.fragment != nil, url.isFileURL {
            return .allowInPage
        }
        return .ignore
    }

    public nonisolated static func extractCopyMessageText(from body: Any) -> String? {
        let text: String?
        if let dict = body as? [String: Any], let value = dict["text"] as? String {
            text = value
        } else if let value = body as? String {
            text = value
        } else {
            text = nil
        }
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    public nonisolated static func mermaidThemeConfig(
        isDark: Bool,
        palette: PhasmColorPalette?
    ) -> [String: Any] {
        let effectiveDark = palette.map { $0.appearance == .dark } ?? isDark
        let bg = palette?.background ?? (effectiveDark ? "#14161a" : "#ffffff")
        let surface = palette?.elevatedBackground ?? (effectiveDark ? "#1c1f26" : "#f6f8fa")
        let fg = palette?.foreground ?? (effectiveDark ? "#e6e8ec" : "#1f2328")
        let fgSecondary = palette?.secondaryForeground ?? (effectiveDark ? "#9aa1ae" : "#59636e")
        let accent = palette?.accent ?? (effectiveDark ? "#5b9cf6" : "#0969da")
        let border = effectiveDark ? "#3b4252" : "#d0d7de"

        return [
            "themeVariables": [
                "darkMode": effectiveDark,
                "background": bg,
                "primaryColor": surface,
                "primaryTextColor": fg,
                "primaryBorderColor": accent,
                "lineColor": fgSecondary,
                "secondaryColor": bg,
                "secondaryTextColor": fg,
                "secondaryBorderColor": border,
                "tertiaryColor": surface,
                "tertiaryTextColor": fg,
                "tertiaryBorderColor": border,
                "mainBkg": surface,
                "nodeBorder": accent,
                "clusterBkg": bg,
                "clusterBorder": border,
                "titleColor": fg,
                "edgeLabelBackground": bg,
                "textColor": fg,
                "fontFamily": #"-apple-system, BlinkMacSystemFont, "SF Pro Text", "Helvetica Neue", sans-serif"#,
                "fontSize": "13.5px",
            ] as [String: Any],
        ]
    }

    public nonisolated static func mermaidThemeConfigJSON(
        isDark: Bool,
        palette: PhasmColorPalette?
    ) -> String? {
        let config = mermaidThemeConfig(isDark: isDark, palette: palette)
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        return json
    }

    public nonisolated static let mermaidControllerScript = #"""
    const mermaid = globalThis.mermaid;
    if (!mermaid) return;

    mermaid.initialize({
      startOnLoad: false,
      securityLevel: 'strict',
      suppressErrorRendering: true,
      theme: 'base',
      themeVariables: (themeConfig && themeConfig.themeVariables) || {},
      flowchart: { htmlLabels: true, useMaxWidth: true },
      sequence: { useMaxWidth: true },
      gantt: { useMaxWidth: true }
    });

    function postCopy(text) {
      if (!text) return;
      try {
        window.webkit.messageHandlers.phasmMermaidCopy.postMessage({ text: String(text) });
      } catch (_) {}
    }

    function flashButton(btn, label) {
      if (!btn) return;
      const original = btn.dataset.originalLabel || btn.textContent;
      btn.dataset.originalLabel = original;
      btn.textContent = label;
      clearTimeout(btn._phasmFlashTimer);
      btn._phasmFlashTimer = setTimeout(() => {
        btn.textContent = original;
      }, 1200);
    }

    let overlay = document.querySelector('.mermaid-overlay');
    if (!overlay) {
      overlay = document.createElement('div');
      overlay.className = 'mermaid-overlay';
      overlay.hidden = true;
      overlay.innerHTML = `
        <div class="mermaid-overlay-bar">
          <span class="mermaid-overlay-title">Mermaid Diagram</span>
          <div class="mermaid-overlay-controls">
            <button type="button" class="mermaid-btn" data-overlay="zoom-out" title="Zoom Out">−</button>
            <span class="mermaid-overlay-zoom" data-overlay="zoom-label">100%</span>
            <button type="button" class="mermaid-btn" data-overlay="zoom-in" title="Zoom In">+</button>
            <button type="button" class="mermaid-btn" data-overlay="fit" title="Fit to View">Fit</button>
            <button type="button" class="mermaid-btn" data-overlay="reset" title="Reset Zoom (100%)">Reset</button>
            <button type="button" class="mermaid-btn" data-overlay="copy-svg" title="Copy SVG">Copy SVG</button>
            <button type="button" class="mermaid-btn" data-overlay="close" title="Close (Esc)">Close</button>
          </div>
        </div>
        <div class="mermaid-overlay-stage">
          <div class="mermaid-overlay-canvas"></div>
        </div>
      `;
      document.body.appendChild(overlay);
    }

    const stage = overlay.querySelector('.mermaid-overlay-stage');
    const canvas = overlay.querySelector('.mermaid-overlay-canvas');
    const zoomLabel = overlay.querySelector('[data-overlay="zoom-label"]');

    const state = {
      scale: 1,
      tx: 0,
      ty: 0,
      svgMarkup: '',
      dragging: false,
      didDrag: false,
      startX: 0,
      startY: 0,
      originTx: 0,
      originTy: 0
    };

    function applyTransform() {
      canvas.style.transform = `translate(${state.tx}px, ${state.ty}px) scale(${state.scale})`;
      zoomLabel.textContent = `${Math.round(state.scale * 100)}%`;
    }

    function measureSVG() {
      const svg = canvas.querySelector('svg');
      if (!svg) return { width: 400, height: 300 };
      const vb = svg.viewBox && svg.viewBox.baseVal;
      if (vb && vb.width > 0 && vb.height > 0) {
        return { width: vb.width, height: vb.height };
      }
      const rect = svg.getBoundingClientRect();
      const w = rect.width / (state.scale || 1);
      const h = rect.height / (state.scale || 1);
      return { width: w > 0 ? w : 400, height: h > 0 ? h : 300 };
    }

    function fitToStage() {
      const rect = stage.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) return;
      const size = measureSVG();
      const pad = 32;
      const availW = Math.max(40, rect.width - pad * 2);
      const availH = Math.max(40, rect.height - pad * 2);
      const fitScale = Math.min(availW / size.width, availH / size.height, 2);
      state.scale = Math.max(0.1, Math.min(8, fitScale));
      state.tx = (rect.width - size.width * state.scale) / 2;
      state.ty = (rect.height - size.height * state.scale) / 2;
      applyTransform();
    }

    function resetZoom() {
      const rect = stage.getBoundingClientRect();
      const size = measureSVG();
      state.scale = 1;
      state.tx = (rect.width - size.width) / 2;
      state.ty = (rect.height - size.height) / 2;
      applyTransform();
    }

    function zoomAround(factor, clientX, clientY) {
      const rect = stage.getBoundingClientRect();
      const cx = clientX - rect.left;
      const cy = clientY - rect.top;
      const nextScale = Math.max(0.1, Math.min(8, state.scale * factor));
      const ratio = nextScale / state.scale;
      state.tx = cx - (cx - state.tx) * ratio;
      state.ty = cy - (cy - state.ty) * ratio;
      state.scale = nextScale;
      applyTransform();
    }

    function openOverlay(svgMarkup) {
      state.svgMarkup = svgMarkup;
      canvas.innerHTML = svgMarkup;
      const svg = canvas.querySelector('svg');
      if (svg) {
        svg.style.maxWidth = 'none';
        const vb = svg.viewBox && svg.viewBox.baseVal;
        if (vb && vb.width > 0 && vb.height > 0) {
          svg.setAttribute('width', String(vb.width));
          svg.setAttribute('height', String(vb.height));
        }
      }
      overlay.hidden = false;
      requestAnimationFrame(() => fitToStage());
    }

    function closeOverlay() {
      overlay.hidden = true;
      canvas.innerHTML = '';
      state.svgMarkup = '';
      state.dragging = false;
      stage.classList.remove('is-dragging');
    }

    if (!overlay.dataset.bound) {
      overlay.dataset.bound = 'true';

      overlay.addEventListener('click', (e) => {
        const btn = e.target.closest('[data-overlay]');
        if (!btn) return;
        const action = btn.dataset.overlay;
        const rect = stage.getBoundingClientRect();
        const midX = rect.left + rect.width / 2;
        const midY = rect.top + rect.height / 2;
        if (action === 'zoom-in') zoomAround(1.25, midX, midY);
        else if (action === 'zoom-out') zoomAround(1 / 1.25, midX, midY);
        else if (action === 'fit') fitToStage();
        else if (action === 'reset') resetZoom();
        else if (action === 'copy-svg') {
          postCopy(state.svgMarkup);
          flashButton(btn, 'Copied');
        } else if (action === 'close') {
          closeOverlay();
        }
      });

      stage.addEventListener('wheel', (e) => {
        e.preventDefault();
        const factor = Math.exp(-e.deltaY * 0.0025);
        zoomAround(factor, e.clientX, e.clientY);
      }, { passive: false });

      stage.addEventListener('pointerdown', (e) => {
        if (e.button !== 0) return;
        state.dragging = true;
        state.didDrag = false;
        state.startX = e.clientX;
        state.startY = e.clientY;
        state.originTx = state.tx;
        state.originTy = state.ty;
        stage.classList.add('is-dragging');
        stage.setPointerCapture(e.pointerId);
      });

      stage.addEventListener('pointermove', (e) => {
        if (!state.dragging) return;
        const dx = e.clientX - state.startX;
        const dy = e.clientY - state.startY;
        if (Math.hypot(dx, dy) > 4) state.didDrag = true;
        state.tx = state.originTx + dx;
        state.ty = state.originTy + dy;
        applyTransform();
      });

      const endDrag = (e) => {
        if (!state.dragging) return;
        const clickedBackdrop = !state.didDrag && e.target === stage;
        state.dragging = false;
        stage.classList.remove('is-dragging');
        if (stage.hasPointerCapture(e.pointerId)) {
          stage.releasePointerCapture(e.pointerId);
        }
        if (clickedBackdrop) closeOverlay();
      };
      stage.addEventListener('pointerup', endDrag);
      stage.addEventListener('pointercancel', endDrag);

      document.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && !overlay.hidden) {
          e.preventDefault();
          closeOverlay();
        }
      });
    }

    const blocks = Array.from(document.querySelectorAll('.mermaid-block'));
    const runID = Date.now();

    for (let i = 0; i < blocks.length; i++) {
      const block = blocks[i];
      const sourceEl = block.querySelector('.mermaid-source code');
      const diagramEl = block.querySelector('.mermaid-diagram');
      const errorEl = block.querySelector('.mermaid-error');
      const toggleBtn = block.querySelector('[data-action="toggle-mode"]');
      const copySvgBtn = block.querySelector('[data-action="copy-svg"]');
      const copySourceBtn = block.querySelector('[data-action="copy-source"]');
      const expandBtn = block.querySelector('button[data-action="expand"]');

      const source = sourceEl ? sourceEl.textContent || '' : '';

      if (!block.dataset.bound) {
        block.dataset.bound = 'true';

        if (toggleBtn) {
          toggleBtn.addEventListener('click', () => {
            if (block.dataset.rendered !== 'true') return;
            const nextMode = block.dataset.mode === 'source' ? 'diagram' : 'source';
            block.dataset.mode = nextMode;
            toggleBtn.textContent = nextMode === 'source' ? 'Diagram' : 'Source';
            toggleBtn.title = nextMode === 'source' ? 'Show Diagram' : 'Show Source';
          });
        }

        if (copySourceBtn) {
          copySourceBtn.addEventListener('click', () => {
            postCopy(source);
            flashButton(copySourceBtn, 'Copied');
          });
        }

        if (copySvgBtn) {
          copySvgBtn.addEventListener('click', () => {
            const svg = diagramEl && diagramEl.querySelector('svg');
            if (!svg) return;
            postCopy(svg.outerHTML);
            flashButton(copySvgBtn, 'Copied');
          });
        }

        const handleExpand = () => {
          if (block.dataset.rendered !== 'true') return;
          const svg = diagramEl && diagramEl.querySelector('svg');
          if (!svg) return;
          openOverlay(svg.outerHTML);
        };

        if (expandBtn) expandBtn.addEventListener('click', handleExpand);
        if (diagramEl) diagramEl.addEventListener('click', handleExpand);
      }

      if (!source.trim()) {
        block.dataset.rendered = 'false';
        if (errorEl) {
          errorEl.textContent = 'Mermaid diagram is empty.';
          errorEl.hidden = false;
        }
        if (toggleBtn) toggleBtn.disabled = true;
        if (copySvgBtn) copySvgBtn.disabled = true;
        if (expandBtn) expandBtn.disabled = true;
        continue;
      }

      const renderID = `phasm-mermaid-${runID}-${i}`;
      try {
        const result = await mermaid.render(renderID, source);
        if (diagramEl) {
          diagramEl.innerHTML = result.svg;
          if (typeof result.bindFunctions === 'function') {
            result.bindFunctions(diagramEl);
          }
        }
        block.dataset.rendered = 'true';
        block.dataset.mode = 'diagram';
        delete block.dataset.error;
        if (errorEl) {
          errorEl.textContent = '';
          errorEl.hidden = true;
        }
        if (toggleBtn) {
          toggleBtn.disabled = false;
          toggleBtn.textContent = 'Source';
          toggleBtn.title = 'Show Source';
        }
        if (copySvgBtn) copySvgBtn.disabled = false;
        if (expandBtn) expandBtn.disabled = false;
      } catch (err) {
        const stale = document.getElementById('d' + renderID);
        if (stale) stale.remove();
        block.dataset.rendered = 'false';
        block.dataset.error = 'true';
        const message = (err && (err.message || err.str)) ? String(err.message || err.str) : String(err);
        if (errorEl) {
          errorEl.textContent = 'Mermaid syntax error: ' + message;
          errorEl.hidden = false;
        }
        if (toggleBtn) toggleBtn.disabled = true;
        if (copySvgBtn) copySvgBtn.disabled = true;
        if (expandBtn) expandBtn.disabled = true;
      }
    }
    """#
}
