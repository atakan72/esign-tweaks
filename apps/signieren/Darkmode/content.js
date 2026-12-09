// Invert light pages only: sites that already have a dark background or declare a dark scheme stay as they are.
(() => {
  const css = "html{filter:invert(.92) hue-rotate(180deg)!important;background:#fff!important}" +
    "img,video,picture,canvas,iframe,svg image,[style*='background-image']{filter:invert(1) hue-rotate(180deg)!important}";
  const style = document.createElement("style");
  style.textContent = css;
  document.documentElement.appendChild(style);
  addEventListener("DOMContentLoaded", () => {
    const meta = document.querySelector("meta[name='color-scheme']")?.content || "";
    style.disabled = true;  // measure the page's own colours
    const bg = getComputedStyle(document.body).backgroundColor.match(/\d+/g)?.map(Number) || [255, 255, 255];
    const light = bg.length < 4 || bg[3] !== 0 ? (bg[0] * 299 + bg[1] * 587 + bg[2] * 114) / 1000 > 128 : true;
    style.disabled = !light || /dark/.test(meta) && !/light/.test(meta);
  });
})();
