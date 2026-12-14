(() => {
  const STORAGE_KEY = "phasm-theme";
  const root = document.documentElement;

  const setTheme = (theme) => {
    root.setAttribute("data-theme", theme);
    const favicon = document.getElementById("site-favicon");
    if (favicon) {
      const iconHref =
        theme === "light" ? favicon.dataset.iconLight : favicon.dataset.iconDark;
      if (iconHref) {
        favicon.setAttribute("href", iconHref);
      }
    }
    try {
      localStorage.setItem(STORAGE_KEY, theme);
    } catch (_) {}
  };

  const themeBtn = document.getElementById("theme-toggle");
  if (themeBtn) {
    themeBtn.addEventListener("click", () => {
      const current = root.getAttribute("data-theme") === "light" ? "light" : "dark";
      setTheme(current === "dark" ? "light" : "dark");
    });
  }

  document.querySelectorAll("[data-copy-target], [data-copy]").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const directText = btn.getAttribute("data-copy");
      let text = directText ? directText.trim() : "";
      if (!text) {
        const targetId = btn.getAttribute("data-copy-target");
        const target = targetId ? document.getElementById(targetId) : null;
        if (!target) return;
        text = target.textContent.trim();
      }

      const defaultLabel = btn.getAttribute("data-label") || btn.textContent.trim();
      const copiedLabel = btn.getAttribute("data-copied-label") || "Copied";

      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = copiedLabel;
        btn.classList.add("copied");
        window.setTimeout(() => {
          btn.textContent = defaultLabel;
          btn.classList.remove("copied");
        }, 1600);
      } catch (_) {}
    });
  });

  const AUTO_ADVANCE_MS = 6500;
  const reducedMotionQuery = window.matchMedia
    ? window.matchMedia("(prefers-reduced-motion: reduce)")
    : { matches: false };

  const featureRegistry = new Map();

  const initShowcase = (showcase) => {
    const items = Array.from(showcase.querySelectorAll(".accordion-item"));
    const triggers = items.map((item) => item.querySelector(".accordion-trigger"));
    const slides = Array.from(showcase.querySelectorAll(".stage-slide"));
    const tablist = showcase.querySelector(".showcase-accordion");
    const section = showcase.closest(".showcase-section") || showcase;

    if (!items.length || items.length !== slides.length) return null;

    let activeIndex = Math.max(
      0,
      items.findIndex((item) => item.classList.contains("is-active"))
    );
    let isVisible = false;
    let isHovering = false;
    let isFocused = false;
    let isManual = reducedMotionQuery.matches;
    let timerId = null;
    let timerStartedAt = 0;
    let remainingMs = AUTO_ADVANCE_MS;

    const clearTimer = () => {
      if (timerId !== null) {
        window.clearTimeout(timerId);
        timerId = null;
      }
    };

    const restartProgressBar = (item) => {
      const bar = item.querySelector(".accordion-progress span");
      if (!bar) return;
      bar.style.animation = "none";
      void bar.offsetWidth;
      bar.style.animation = "";
    };

    const canAutoAdvance = () =>
      !isManual && !reducedMotionQuery.matches && isVisible && !isHovering && !isFocused;

    const scheduleNext = () => {
      clearTimer();
      if (!canAutoAdvance()) return;
      timerStartedAt = Date.now();
      timerId = window.setTimeout(() => {
        timerId = null;
        activate((activeIndex + 1) % items.length, { fromAuto: true });
      }, Math.max(remainingMs, 50));
    };

    const pause = () => {
      if (timerId !== null) {
        remainingMs = Math.max(0, remainingMs - (Date.now() - timerStartedAt));
        clearTimer();
      }
      showcase.classList.add("is-paused");
    };

    const resume = () => {
      if (!canAutoAdvance()) return;
      showcase.classList.remove("is-paused");
      scheduleNext();
    };

    const stopAutoAdvance = () => {
      isManual = true;
      clearTimer();
      showcase.classList.remove("is-auto-playing", "is-paused");
      showcase.classList.add("is-manual");
    };

    const activate = (index, { fromAuto = false, focus = false } = {}) => {
      const nextIndex = (index + items.length) % items.length;
      activeIndex = nextIndex;
      remainingMs = AUTO_ADVANCE_MS;

      items.forEach((item, i) => {
        const active = i === nextIndex;
        item.classList.toggle("is-active", active);
        const trigger = triggers[i];
        if (trigger) {
          trigger.setAttribute("aria-selected", active ? "true" : "false");
          trigger.setAttribute("tabindex", active ? "0" : "-1");
        }
        const slide = slides[i];
        if (slide) {
          slide.classList.toggle("is-active", active);
          if (active) {
            slide.removeAttribute("aria-hidden");
          } else {
            slide.setAttribute("aria-hidden", "true");
          }
        }
      });

      if (!fromAuto) {
        stopAutoAdvance();
      } else {
        restartProgressBar(items[nextIndex]);
        scheduleNext();
      }

      if (focus && triggers[nextIndex]) {
        triggers[nextIndex].focus();
      }
    };

    triggers.forEach((trigger, index) => {
      if (!trigger) return;
      trigger.addEventListener("click", () => {
        activate(index);
      });
    });

    if (tablist) {
      tablist.addEventListener("keydown", (event) => {
        if (event.key === "ArrowDown") {
          event.preventDefault();
          activate(activeIndex + 1, { focus: true });
        } else if (event.key === "ArrowUp") {
          event.preventDefault();
          activate(activeIndex - 1, { focus: true });
        } else if (event.key === "Home") {
          event.preventDefault();
          activate(0, { focus: true });
        } else if (event.key === "End") {
          event.preventDefault();
          activate(items.length - 1, { focus: true });
        }
      });
    }

    showcase.addEventListener("mouseenter", () => {
      isHovering = true;
      if (!isManual) pause();
    });

    showcase.addEventListener("mouseleave", () => {
      isHovering = false;
      if (!isManual) resume();
    });

    showcase.addEventListener("focusin", () => {
      isFocused = true;
      if (!isManual) pause();
    });

    showcase.addEventListener("focusout", (event) => {
      if (event.relatedTarget && showcase.contains(event.relatedTarget)) return;
      isFocused = false;
      if (!isManual) resume();
    });

    if (isManual) {
      showcase.classList.add("is-manual");
    } else {
      showcase.classList.add("is-auto-playing", "is-paused");
    }

    if ("IntersectionObserver" in window && !isManual) {
      const observer = new IntersectionObserver(
        (entries) => {
          entries.forEach((entry) => {
            if (entry.target !== showcase) return;
            isVisible = entry.isIntersecting;
            if (isManual) return;
            if (isVisible) {
              if (remainingMs === AUTO_ADVANCE_MS) {
                restartProgressBar(items[activeIndex]);
              }
              resume();
            } else {
              pause();
            }
          });
        },
        { threshold: 0.25 }
      );
      observer.observe(showcase);
    } else if (!isManual) {
      isVisible = true;
      restartProgressBar(items[activeIndex]);
      resume();
    }

    const controller = {
      activateByIndex: (index) => activate(index),
      section,
    };

    items.forEach((item, index) => {
      const key = item.getAttribute("data-feature");
      if (key) {
        featureRegistry.set(key, { controller, index, section });
      }
    });

    return controller;
  };

  document.querySelectorAll(".feature-showcase").forEach(initShowcase);

  const navigateToFeature = (hash, { scroll = true, updateHistory = false } = {}) => {
    const key = (hash || "").replace(/^#/, "");
    const entry = featureRegistry.get(key);
    if (!entry) return false;

    entry.controller.activateByIndex(entry.index);
    if (updateHistory && window.history && window.history.pushState) {
      window.history.pushState(null, "", `#${key}`);
    }
    if (scroll && entry.section) {
      entry.section.scrollIntoView({
        behavior: reducedMotionQuery.matches ? "auto" : "smooth",
        block: "start",
      });
    }
    return true;
  };

  document.querySelectorAll('a[href^="#"]').forEach((link) => {
    const href = link.getAttribute("href");
    if (!href || href === "#") return;
    const key = href.slice(1);
    if (!featureRegistry.has(key)) return;

    link.addEventListener("click", (event) => {
      event.preventDefault();
      navigateToFeature(href, { scroll: true, updateHistory: true });
    });
  });

  window.addEventListener("hashchange", () => {
    navigateToFeature(window.location.hash, { scroll: true });
  });

  if (window.location.hash) {
    const key = window.location.hash.slice(1);
    if (featureRegistry.has(key)) {
      const isSectionId = Boolean(document.getElementById(key));
      navigateToFeature(window.location.hash, { scroll: !isSectionId });
    }
  }
})();
