// Trim on Save: strips trailing blanks before each save, for the languages the user picks.
const skipped = () => app.storage.get('skipped') || ['Markdown'];

app.on('beforeSave', (doc) => {
  if (skipped().includes(doc.language)) return;
  const ed = app.editor;
  const text = ed.text;
  const trimmed = text.replace(/[ \t]+(?=\r?\n|$)/g, '');
  if (trimmed !== text) ed.text = trimmed;
});

app.addCommand('Trim on Save for This Kind of File (On/Off)', () => {
  const lang = app.editor.language;
  const list = skipped();
  const on = list.includes(lang);
  app.storage.set('skipped', on ? list.filter((l) => l !== lang) : list.concat([lang]));
  app.message(on ? lang + ' files are now trimmed when saved.' : lang + ' files are no longer trimmed when saved.');
});
