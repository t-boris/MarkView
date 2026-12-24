// Data viewers: the hand-over between content types, and the pure parts offered for checks.
(function (data) {
    'use strict';

    if (!data.container) return;


    const page = /** @type {any} */ (window);

    // Other content types take over the editor area.
    const wrap = (name) => {
        const original = page[name];
        if (typeof original !== 'function') return;
        page[name] = function () { page.leaveDataView(); return original.apply(this, arguments); };
    };
    ['setContent', 'setStructuredContent', 'setCodeContent'].forEach(wrap);
    const { analyseLog, parseText, loadRows, cellValue } = data;
    page.MVDataViewers = { analyseLog, parseText, loadRows, cellValue };
})(mvData);
