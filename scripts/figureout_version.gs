/** @OnlyCurrentDoc */
// Bound to FigureOut Data Sheet. A simple edit trigger requires no deployment.
function onEdit(e) {
  const name = e.range.getSheet().getName();
  if (name === 'Translations' || /stage/i.test(name)) {
    stampFigureOutVersion(e.source);
  }
}

// Register once as an installable "On change" trigger for structural changes.
function onFigureOutChange(e) {
  if (e.changeType !== 'EDIT' && e.changeType !== 'FORMAT') {
    stampFigureOutVersion(e.source);
  }
}

function stampFigureOutVersion(book) {
  const lock = LockService.getDocumentLock();
  lock.waitLock(10000);
  try {
    const tab = book.getSheetByName('FigureOutVersion');
    const headers = tab.getRange(1, 1, 1, tab.getLastColumn()).getValues()[0]
      .map(value => String(value).trim());
    const index = headers.indexOf('UpdatedAtUtc');
    if (index < 0 || index !== headers.lastIndexOf('UpdatedAtUtc')) {
      throw new Error('Missing or duplicate UpdatedAtUtc');
    }
    const cell = tab.getRange(2, index + 1);
    const previous = Date.parse(cell.getValue());
    if (!Number.isFinite(previous)) throw new Error('Invalid UpdatedAtUtc');
    cell.setNumberFormat('@').setValue(new Date(Math.max(Date.now(), previous + 1)).toISOString());
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}
