const field = document.getElementById('text');
const post = (body) => window.webkit.messageHandlers.pilot.postMessage(body);

// Text left behind by a click elsewhere is still there the next time
window.ask = (placeholder) => {
  field.placeholder = placeholder;
  field.focus();
  field.select();
};

field.addEventListener('keydown', (e) => {
  if (e.isComposing || (e.key !== 'Enter' && e.key !== 'Escape')) return;
  e.preventDefault();
  const text = e.key === 'Enter' ? field.value.trim() : '';
  field.value = '';
  post({ text });
});
