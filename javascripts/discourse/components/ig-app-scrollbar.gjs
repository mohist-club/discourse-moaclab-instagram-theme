import Component from "@glimmer/component";
import { modifier } from "ember-modifier";

const TOOLBAR = 52;
const MIN_THUMB = 32;

// The client's page scrollbar. In the client the native one runs the whole
// window height, so the fixed tab bar stops short of it; the theme hides it
// (scss/desktop-app.scss) and draws this one from under the tab bar down.
// It still scrolls the window, so Discourse's own scrolling (infinite
// lists, the post stream, sticky headers) is unchanged.
export default class IgAppScrollbar extends Component {
  setup = modifier((track) => {
    const thumb = track.querySelector(".ig-app-scrollbar__thumb");
    const root = document.documentElement;
    let frame = 0;
    let hideTimer = 0;
    let drag = null;

    const metrics = () => {
      const view = window.innerHeight;
      const content = root.scrollHeight;
      const trackH = Math.max(0, view - TOOLBAR);
      const thumbH = Math.max(
        MIN_THUMB,
        Math.round((trackH * view) / Math.max(content, 1))
      );
      return {
        view,
        content,
        trackH,
        thumbH,
        range: Math.max(0, content - view),
        travel: Math.max(1, trackH - thumbH),
      };
    };

    const render = () => {
      frame = 0;
      const m = metrics();
      if (m.range <= 0) {
        track.hidden = true;
        return;
      }
      track.hidden = false;
      const top = Math.round((m.travel * window.scrollY) / m.range);
      thumb.style.height = `${m.thumbH}px`;
      thumb.style.transform = `translateY(${top}px)`;
    };

    const schedule = () => {
      if (!frame) {
        frame = requestAnimationFrame(render);
      }
    };

    // shown while scrolling, then fades like an overlay scrollbar
    const wake = () => {
      track.classList.add("is-active");
      clearTimeout(hideTimer);
      hideTimer = setTimeout(() => {
        if (!drag) {
          track.classList.remove("is-active");
        }
      }, 1200);
    };

    const onScroll = () => {
      schedule();
      wake();
    };

    const onThumbDown = (event) => {
      if (event.button !== 0) {
        return;
      }
      event.preventDefault();
      event.stopPropagation();
      drag = { y: event.clientY, scroll: window.scrollY };
      thumb.setPointerCapture(event.pointerId);
      track.classList.add("is-dragging");
    };

    const onThumbMove = (event) => {
      if (!drag) {
        return;
      }
      const m = metrics();
      const dy = event.clientY - drag.y;
      window.scrollTo(0, drag.scroll + (dy * m.range) / m.travel);
    };

    const onThumbUp = (event) => {
      if (!drag) {
        return;
      }
      drag = null;
      thumb.releasePointerCapture?.(event.pointerId);
      track.classList.remove("is-dragging");
      wake();
    };

    // a click on the track pages up or down, as the native one does
    const onTrackDown = (event) => {
      if (event.button !== 0 || event.target === thumb) {
        return;
      }
      event.preventDefault();
      const below =
        event.clientY > thumb.getBoundingClientRect().top + thumb.offsetHeight;
      window.scrollBy({
        top: (below ? 1 : -1) * window.innerHeight * 0.9,
        behavior: "smooth",
      });
    };

    const resize = new ResizeObserver(schedule);
    resize.observe(document.body);

    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", schedule);
    thumb.addEventListener("pointerdown", onThumbDown);
    thumb.addEventListener("pointermove", onThumbMove);
    thumb.addEventListener("pointerup", onThumbUp);
    thumb.addEventListener("pointercancel", onThumbUp);
    track.addEventListener("pointerdown", onTrackDown);
    track.addEventListener("pointerenter", wake);
    render();

    return () => {
      resize.disconnect();
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", schedule);
      thumb.removeEventListener("pointerdown", onThumbDown);
      thumb.removeEventListener("pointermove", onThumbMove);
      thumb.removeEventListener("pointerup", onThumbUp);
      thumb.removeEventListener("pointercancel", onThumbUp);
      track.removeEventListener("pointerdown", onTrackDown);
      track.removeEventListener("pointerenter", wake);
      cancelAnimationFrame(frame);
      clearTimeout(hideTimer);
    };
  });

  <template>
    <div class="ig-app-scrollbar" aria-hidden="true" {{this.setup}}>
      <div class="ig-app-scrollbar__thumb"></div>
    </div>
  </template>
}
