(() => {
  'use strict';

  const root = document.documentElement;
  const reducedMotionQuery = window.matchMedia('(prefers-reduced-motion: reduce)');
  const finePointerQuery = window.matchMedia('(pointer: fine)');
  const prefersReducedMotion = () => reducedMotionQuery.matches;

  root.classList.add('js-ready');

  /* ========================================================================
     1. Bilingual Language Toggle (zh-CN / en)
     ======================================================================== */
  const langBtn = document.querySelector('.lang-toggle');
  const themeBtn = document.querySelector('.theme-toggle');

  const getCurrentLang = () => (root.lang === 'en' ? 'en' : 'zh');

  const updateControlLabels = () => {
    const lang = getCurrentLang();
    if (langBtn) {
      langBtn.setAttribute('aria-pressed', String(lang === 'en'));
      langBtn.setAttribute('aria-label', lang === 'en' ? '切换到中文' : 'Switch to English');
    }
    if (themeBtn) {
      themeBtn.setAttribute('aria-label', lang === 'en' ? 'Toggle light or dark theme' : '切换深浅色主题');
    }
  };

  const applyLanguage = (language) => {
    const lang = language === 'en' ? 'en' : 'zh';
    root.lang = lang === 'en' ? 'en' : 'zh-CN';

    document.querySelectorAll('[data-zh]').forEach((el) => {
      const value = el.dataset[lang];
      if (value !== undefined) {
        el.textContent = value;
      }
    });

    document.title = lang === 'en'
      ? 'PixParo - See the difference, side by side.'
      : 'PixParo - 并排对比，看见每一处不同';

    const metaDesc = document.querySelector('meta[name="description"]');
    if (metaDesc) {
      metaDesc.setAttribute(
        'content',
        lang === 'en'
          ? 'PixParo is a native macOS workspace for comparing image datasets side by side with synced zoom, local magnification, and export.'
          : 'PixParo 是一款原生 macOS 图像数据集对比工作台。并排查看原图、参考图与多个方法结果，同步缩放、局部放大并导出。'
      );
    }

    updateControlLabels();
    try {
      localStorage.setItem('pixparo-lang', lang);
    } catch (_) {}
  };

  if (langBtn) {
    try {
      const savedLang = localStorage.getItem('pixparo-lang');
      if (savedLang === 'en' || savedLang === 'zh') {
        applyLanguage(savedLang);
      } else {
        updateControlLabels();
      }
    } catch (_) {
      updateControlLabels();
    }

    langBtn.addEventListener('click', () => {
      applyLanguage(getCurrentLang() === 'en' ? 'zh' : 'en');
    });
  }

  /* ========================================================================
     2. Dual Theme Toggle (Dark default / Light auto + manual override)
     ======================================================================== */
  const getEffectiveTheme = () => {
    if (root.dataset.theme === 'light' || root.dataset.theme === 'dark') {
      return root.dataset.theme;
    }
    return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'light';
  };

  if (themeBtn) {
    themeBtn.addEventListener('click', () => {
      const next = getEffectiveTheme() === 'light' ? 'dark' : 'light';
      root.dataset.theme = next;
      try {
        localStorage.setItem('pixparo-theme', next);
      } catch (_) {}
    });
  }

  /* ========================================================================
     3. Mobile Navigation Drawer
     ======================================================================== */
  const menuBtn = document.querySelector('.mobile-menu-btn');
  const drawer = document.getElementById('mobile-drawer');

  const closeDrawer = () => {
    if (!menuBtn || !drawer) return;
    drawer.hidden = true;
    menuBtn.setAttribute('aria-expanded', 'false');
  };

  if (menuBtn && drawer) {
    menuBtn.addEventListener('click', () => {
      const isOpen = menuBtn.getAttribute('aria-expanded') === 'true';
      drawer.hidden = isOpen;
      menuBtn.setAttribute('aria-expanded', String(!isOpen));
    });

    drawer.querySelectorAll('a').forEach((link) => {
      link.addEventListener('click', closeDrawer);
    });

    document.addEventListener('keydown', (event) => {
      if (event.key === 'Escape' && !drawer.hidden) {
        closeDrawer();
        menuBtn.focus();
      }
    });
  }

  /* ========================================================================
     4. Sticky Header & Scroll Spy (IntersectionObserver - zero scroll listeners)
     ======================================================================== */
  const header = document.querySelector('.site-header');
  const sentinel = document.querySelector('.nav-sentinel');

  if (header && sentinel && 'IntersectionObserver' in window) {
    const navObserver = new IntersectionObserver(
      (entries) => {
        const entry = entries[0];
        if (!entry) return;
        header.classList.toggle('is-scrolled', !entry.isIntersecting);
      },
      { threshold: 0 }
    );
    navObserver.observe(sentinel);
  }

  const navLinks = Array.from(document.querySelectorAll('.main-nav a[href^="#"]'));
  const observedSections = navLinks
    .map((link) => document.querySelector(link.getAttribute('href')))
    .filter(Boolean);

  if (observedSections.length > 0 && 'IntersectionObserver' in window) {
    const spyObserver = new IntersectionObserver(
      (entries) => {
        entries.forEach((entry) => {
          if (!entry.isIntersecting) return;
          const id = `#${entry.target.id}`;
          navLinks.forEach((link) => {
            link.classList.toggle('is-active', link.getAttribute('href') === id);
          });
        });
      },
      { rootMargin: '-32% 0px -56% 0px', threshold: 0 }
    );
    observedSections.forEach((section) => spyObserver.observe(section));
  }

  /* ========================================================================
     5. Staggered Scroll Reveals (IntersectionObserver)
     ======================================================================== */
  const revealTargets = document.querySelectorAll('.reveal');

  if (revealTargets.length > 0) {
    if (prefersReducedMotion() || !('IntersectionObserver' in window)) {
      revealTargets.forEach((el) => el.classList.add('is-visible'));
    } else {
      const revealObserver = new IntersectionObserver(
        (entries, observer) => {
          entries.forEach((entry) => {
            if (!entry.isIntersecting) return;
            entry.target.classList.add('is-visible');
            observer.unobserve(entry.target);
          });
        },
        { threshold: 0.12, rootMargin: '0px 0px -48px 0px' }
      );
      revealTargets.forEach((el) => revealObserver.observe(el));
    }
  }

  /* ========================================================================
     6. Hero 3D Perspective Tilt & Card Spotlight (Fine pointer + no reduced motion)
     ======================================================================== */
  if (finePointerQuery.matches && !prefersReducedMotion()) {
    const tiltEl = document.querySelector('[data-tilt]');
    if (tiltEl) {
      let tiltRaf = 0;
      let targetRx = 0;
      let targetRy = 0;
      let currentRx = 0;
      let currentRy = 0;
      let glareX = 50;
      let glareY = 20;
      let glareOpacity = 0;

      const animateTilt = () => {
        currentRx += (targetRx - currentRx) * 0.14;
        currentRy += (targetRy - currentRy) * 0.14;
        tiltEl.style.setProperty('--rx', `${currentRx.toFixed(2)}deg`);
        tiltEl.style.setProperty('--ry', `${currentRy.toFixed(2)}deg`);
        tiltEl.style.setProperty('--gx', `${glareX.toFixed(1)}%`);
        tiltEl.style.setProperty('--gy', `${glareY.toFixed(1)}%`);
        tiltEl.style.setProperty('--glare-o', String(glareOpacity));

        if (Math.abs(targetRx - currentRx) > 0.03 || Math.abs(targetRy - currentRy) > 0.03) {
          tiltRaf = requestAnimationFrame(animateTilt);
        } else {
          tiltRaf = 0;
        }
      };

      const scheduleTilt = () => {
        if (!tiltRaf) tiltRaf = requestAnimationFrame(animateTilt);
      };

      tiltEl.addEventListener('pointermove', (event) => {
        const rect = tiltEl.getBoundingClientRect();
        const px = (event.clientX - rect.left) / rect.width;
        const py = (event.clientY - rect.top) / rect.height;
        targetRx = (0.5 - py) * 3.2;
        targetRy = (px - 0.5) * 3.8;
        glareX = px * 100;
        glareY = py * 100;
        glareOpacity = 1;
        scheduleTilt();
      });

      tiltEl.addEventListener('pointerleave', () => {
        targetRx = 0;
        targetRy = 0;
        glareOpacity = 0;
        scheduleTilt();
      });
    }

    // Cursor-reactive spotlight illumination on bento and download cards
    document.querySelectorAll('.spotlight-card').forEach((card) => {
      let spotRaf = 0;
      let lastX = 0;
      let lastY = 0;

      card.addEventListener('pointermove', (event) => {
        const rect = card.getBoundingClientRect();
        lastX = event.clientX - rect.left;
        lastY = event.clientY - rect.top;
        if (!spotRaf) {
          spotRaf = requestAnimationFrame(() => {
            card.style.setProperty('--spot-x', `${lastX.toFixed(1)}px`);
            card.style.setProperty('--spot-y', `${lastY.toFixed(1)}px`);
            spotRaf = 0;
          });
        }
      });
    });

    // Subtle magnetic hover feedback on primary CTAs
    document.querySelectorAll('.magnetic-btn').forEach((btn) => {
      let magRaf = 0;
      let dx = 0;
      let dy = 0;

      btn.addEventListener('pointermove', (event) => {
        const rect = btn.getBoundingClientRect();
        dx = ((event.clientX - rect.left) / rect.width - 0.5) * 7;
        dy = ((event.clientY - rect.top) / rect.height - 0.5) * 5;
        if (!magRaf) {
          magRaf = requestAnimationFrame(() => {
            btn.style.transform = `translate3d(${dx.toFixed(1)}px, ${dy.toFixed(1)}px, 0)`;
            magRaf = 0;
          });
        }
      });

      btn.addEventListener('pointerleave', () => {
        if (magRaf) {
          cancelAnimationFrame(magRaf);
          magRaf = 0;
        }
        btn.style.transform = '';
      });
    });
  }

  /* ========================================================================
     7. Interactive Synchronized 4-Panel Magnification Loupe
     ======================================================================== */
  const loupeStage = document.querySelector('[data-loupe-stage]');

  if (loupeStage) {
    const panels = Array.from(loupeStage.querySelectorAll('[data-loupe-panel]'));
    const presetButtons = Array.from(loupeStage.querySelectorAll('[data-preset]'));
    const zoomButtons = Array.from(loupeStage.querySelectorAll('[data-zoom]'));
    const coordDisplay = loupeStage.querySelector('[data-coord-display]');

    // Real sample resolution shown in PixParo screenshot metadata (600 x 400)
    const SAMPLE_W = 600;
    const SAMPLE_H = 400;

    let zoom = 3;
    let curX = 0.51;
    let curY = 0.11;
    let dstX = curX;
    let dstY = curY;
    let animRaf = 0;

    // Initialize lens backgrounds from each panel's real image source
    const panelState = panels.map((panel) => {
      const lens = panel.querySelector('.loupe-lens');
      const reticle = panel.querySelector('.loupe-reticle');
      const src = panel.dataset.src;
      if (lens && src) {
        lens.style.backgroundImage = `url("${src}")`;
      }
      return { panel, lens, reticle };
    });

    const clamp = (value, min, max) => Math.max(min, Math.min(max, value));

    const renderLoupes = () => {
      if (coordDisplay) {
        const px = Math.round(curX * SAMPLE_W);
        const py = Math.round(curY * SAMPLE_H);
        coordDisplay.textContent = `${String(px).padStart(3, '0')}, ${String(py).padStart(3, '0')}`;
      }

      panelState.forEach(({ panel, lens, reticle }) => {
        const rect = panel.getBoundingClientRect();
        if (!rect.width || !rect.height) return;

        const targetX = curX * rect.width;
        const targetY = curY * rect.height;

        if (reticle) {
          reticle.style.setProperty('--rx-px', `${targetX.toFixed(1)}px`);
          reticle.style.setProperty('--ry-px', `${targetY.toFixed(1)}px`);
        }

        if (lens) {
          const lensW = lens.offsetWidth || 132;
          const lensH = lens.offsetHeight || 132;
          const gap = 22;
          const margin = 12;

          // Place lens beside target without obscuring reticle or clipping outside bounds
          let lensX = targetX + gap;
          if (lensX + lensW + margin > rect.width) {
            lensX = targetX - lensW - gap;
          }
          lensX = clamp(lensX, margin, rect.width - lensW - margin);

          let lensY = targetY - lensH * 0.5;
          lensY = clamp(lensY, margin, rect.height - lensH - margin);

          lens.style.setProperty('--lx-px', `${lensX.toFixed(1)}px`);
          lens.style.setProperty('--ly-px', `${lensY.toFixed(1)}px`);

          const bgW = rect.width * zoom;
          const bgH = rect.height * zoom;
          const bgPosX = -(targetX * zoom - lensW * 0.5);
          const bgPosY = -(targetY * zoom - lensH * 0.5);

          lens.style.backgroundSize = `${bgW.toFixed(1)}px ${bgH.toFixed(1)}px`;
          lens.style.backgroundPosition = `${bgPosX.toFixed(1)}px ${bgPosY.toFixed(1)}px`;
        }
      });
    };

    const tickLoupe = () => {
      if (prefersReducedMotion()) {
        curX = dstX;
        curY = dstY;
        renderLoupes();
        animRaf = 0;
        return;
      }

      curX += (dstX - curX) * 0.24;
      curY += (dstY - curY) * 0.24;
      renderLoupes();

      if (Math.abs(dstX - curX) > 0.0015 || Math.abs(dstY - curY) > 0.0015) {
        animRaf = requestAnimationFrame(tickLoupe);
      } else {
        curX = dstX;
        curY = dstY;
        renderLoupes();
        animRaf = 0;
      }
    };

    const moveTo = (nx, ny, clearPresets) => {
      dstX = clamp(nx, 0.06, 0.94);
      dstY = clamp(ny, 0.08, 0.92);
      if (clearPresets) {
        presetButtons.forEach((btn) => btn.classList.remove('is-active'));
      }
      if (!animRaf) {
        animRaf = requestAnimationFrame(tickLoupe);
      }
    };

    const handlePointer = (panel, event) => {
      const rect = panel.getBoundingClientRect();
      if (!rect.width || !rect.height) return;
      const nx = (event.clientX - rect.left) / rect.width;
      const ny = (event.clientY - rect.top) / rect.height;
      moveTo(nx, ny, true);
    };

    panels.forEach((panel) => {
      let dragging = false;

      panel.addEventListener('pointermove', (event) => {
        if (event.pointerType === 'mouse' || dragging) {
          handlePointer(panel, event);
        }
      });

      panel.addEventListener('pointerdown', (event) => {
        dragging = true;
        handlePointer(panel, event);
      });

      panel.addEventListener('pointerup', () => {
        dragging = false;
      });

      panel.addEventListener('pointercancel', () => {
        dragging = false;
      });
    });

    presetButtons.forEach((btn) => {
      btn.addEventListener('click', () => {
        const x = Number.parseFloat(btn.dataset.x);
        const y = Number.parseFloat(btn.dataset.y);
        presetButtons.forEach((item) => item.classList.toggle('is-active', item === btn));
        if (Number.isFinite(x) && Number.isFinite(y)) {
          moveTo(x, y, false);
        }
      });
    });

    zoomButtons.forEach((btn) => {
      btn.addEventListener('click', () => {
        const nextZoom = Number.parseFloat(btn.dataset.zoom);
        if (!Number.isFinite(nextZoom)) return;
        zoom = nextZoom;
        zoomButtons.forEach((item) => {
          const active = item === btn;
          item.classList.toggle('is-active', active);
          item.setAttribute('aria-pressed', String(active));
        });
        renderLoupes();
      });
    });

    if ('ResizeObserver' in window) {
      const ro = new ResizeObserver(() => renderLoupes());
      ro.observe(loupeStage);
    }

    window.addEventListener('load', renderLoupes, { once: true });
    renderLoupes();
  }

  /* ========================================================================
     8. Interactive Workflow Stepper (Tabs + Accessible Keyboard + Gentle Auto-Advance)
     ======================================================================== */
  const workflowStage = document.querySelector('[data-workflow-stage]');

  if (workflowStage) {
    const tabs = Array.from(workflowStage.querySelectorAll('[role="tab"]'));
    const panels = Array.from(workflowStage.querySelectorAll('[role="tabpanel"]'));
    let activeIndex = 0;
    let timerId = 0;
    let inView = false;
    let paused = false;

    const clearTimer = () => {
      if (timerId) {
        window.clearTimeout(timerId);
        timerId = 0;
      }
      tabs.forEach((tab) => tab.classList.remove('is-playing'));
    };

    const scheduleAdvance = () => {
      clearTimer();
      if (prefersReducedMotion() || paused || !inView) return;
      const activeTab = tabs[activeIndex];
      if (activeTab) {
        // Trigger fresh CSS progress fill animation
        void activeTab.offsetWidth;
        activeTab.classList.add('is-playing');
      }
      timerId = window.setTimeout(() => {
        activateTab((activeIndex + 1) % tabs.length, false);
      }, 6500);
    };

    const activateTab = (index, focusTab) => {
      activeIndex = index;
      tabs.forEach((tab, i) => {
        const selected = i === index;
        tab.classList.toggle('is-active', selected);
        tab.setAttribute('aria-selected', String(selected));
        tab.tabIndex = selected ? 0 : -1;
      });
      panels.forEach((panel, i) => {
        const selected = i === index;
        panel.hidden = !selected;
        panel.classList.toggle('is-active', selected);
      });
      if (focusTab && tabs[index]) {
        tabs[index].focus();
      }
      scheduleAdvance();
    };

    tabs.forEach((tab, index) => {
      tab.addEventListener('click', () => activateTab(index, false));
      tab.addEventListener('keydown', (event) => {
        if (event.key === 'ArrowDown' || event.key === 'ArrowRight') {
          event.preventDefault();
          activateTab((index + 1) % tabs.length, true);
        } else if (event.key === 'ArrowUp' || event.key === 'ArrowLeft') {
          event.preventDefault();
          activateTab((index - 1 + tabs.length) % tabs.length, true);
        }
      });
    });

    workflowStage.addEventListener('pointerenter', () => {
      paused = true;
      clearTimer();
    });

    workflowStage.addEventListener('pointerleave', () => {
      paused = false;
      scheduleAdvance();
    });

    workflowStage.addEventListener('focusin', () => {
      paused = true;
      clearTimer();
    });

    workflowStage.addEventListener('focusout', (event) => {
      if (!workflowStage.contains(event.relatedTarget)) {
        paused = false;
        scheduleAdvance();
      }
    });

    if ('IntersectionObserver' in window) {
      const wfObserver = new IntersectionObserver(
        (entries) => {
          inView = Boolean(entries[0] && entries[0].isIntersecting);
          if (inView) {
            scheduleAdvance();
          } else {
            clearTimer();
          }
        },
        { threshold: 0.35 }
      );
      wfObserver.observe(workflowStage);
    }
  }

  /* ========================================================================
     9. Interactive RGB Histogram Source Switcher (Bento Card 2)
     ======================================================================== */
  const inspectorDemo = document.querySelector('[data-inspector-demo]');

  if (inspectorDemo) {
    const buttons = Array.from(inspectorDemo.querySelectorAll('[data-inspector-target]'));
    const layers = Array.from(inspectorDemo.querySelectorAll('[data-inspector-img]'));

    buttons.forEach((btn) => {
      btn.addEventListener('click', () => {
        const target = btn.dataset.inspectorTarget;
        buttons.forEach((item) => {
          const active = item === btn;
          item.classList.toggle('is-active', active);
          item.setAttribute('aria-pressed', String(active));
        });
        layers.forEach((img) => {
          img.classList.toggle('is-active', img.dataset.inspectorImg === target);
        });
      });
    });
  }
})();
