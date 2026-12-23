// JSON Tools: pretty-print or compact JSON.
function transform(indent) {
  const ed = app.editor;
  const whole = ed.selectedText.length === 0;
  const source = whole ? ed.text : ed.selectedText;
  let value;
  try {
    value = JSON.parse(source);
  } catch (e) {
    app.message('This isn\'t valid JSON: ' + e.message);
    return;
  }
  const out = JSON.stringify(value, null, indent);
  if (whole) {
    ed.text = out;
    if (ed.language !== 'JSON') ed.language = 'json';
  } else {
    ed.selectedText = out;
  }
}

app.addCommand('Format JSON', () => transform(app.storage.get('indent') || 2), { key: 'cmd+alt+shift+j' });
app.addCommand('Compact JSON', () => transform(0));
app.addCommand('Set Indent Width…', () => {
  const answer = app.prompt('Spaces per level when formatting JSON:', String(app.storage.get('indent') || 2));
  if (answer === null) return;
  const n = parseInt(answer, 10);
  if (n >= 1 && n <= 8) app.storage.set('indent', n);
  else app.message('Use a number from 1 to 8.');
});
