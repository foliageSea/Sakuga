const comparison = document.querySelector('.comparison');
const slider = comparison.querySelector('input');
function updateComparison() {
  comparison.style.setProperty('--pos', slider.value + '%');
}
slider.addEventListener('input', updateComparison);
updateComparison();

const stage = document.querySelector('.stage');
const motion = window.matchMedia('(prefers-reduced-motion: reduce)');
let pending = false;
function renderStage() {
  pending = false;
  const progress = motion.matches ? 1 : Math.max(0, Math.min(1, (window.innerHeight - stage.getBoundingClientRect().top) / (window.innerHeight * 0.65)));
  stage.style.setProperty('--lift', ((1 - progress) * 24).toFixed(2) + 'px');
  stage.style.setProperty('--scale', (0.96 + progress * 0.04).toFixed(4));
}
function scheduleStage() {
  if (!pending) { pending = true; requestAnimationFrame(renderStage); }
}
window.addEventListener('scroll', scheduleStage, { passive: true });
window.addEventListener('resize', scheduleStage);
motion.addEventListener('change', scheduleStage);
scheduleStage();
