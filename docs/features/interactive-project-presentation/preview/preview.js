(function () {
  var defaults = { list: '3', tree: '0', active: '', search: 'idle', from: '3', returned: '0', restored: '0', regen: '0' };
  var keys = ['list', 'tree', 'active', 'search', 'from', 'returned', 'restored', 'regen'];
  var S = {
    empty:    { screen: 'list', list: '0', active: 'list' },
    list:     { screen: 'list', list: '2', active: 'list' },
    gen:      { screen: 'gen', tree: '0' },
    o1:       { screen: 'o1', tree: '1', active: 'overview' },
    o3:       { screen: 'o3', tree: '1', active: 'overview' },
    sel:      { screen: 'sel', tree: '1', active: 'overview' },
    bg:       { screen: 'o3', tree: '1', active: 'overview', search: 'gen' },
    bg4:      { screen: 'o4', tree: '1', active: 'overview', search: 'gen' },
    ready:    { screen: 'o3', tree: '2', active: 'overview', search: 'ready' },
    ready4:   { screen: 'o4', tree: '2', active: 'overview', search: 'ready' },
    fail:     { screen: 'o3', tree: '1', active: 'overview', search: 'fail' },
    search:   { screen: 'search', tree: '3', active: 'search', search: 'ready', from: '3' },
    index:    { screen: 'index', tree: '3', active: 'index', search: 'ready', from: '3' },
    back:     { screen: 'o3', tree: '3', active: 'overview', search: 'ready', returned: '1' },
    search4:  { screen: 'search', tree: '3', active: 'search', search: 'ready', from: '4' },
    back4:    { screen: 'o4', tree: '3', active: 'overview', search: 'ready', returned: '1' },
    list3:    { screen: 'list', tree: '4', active: 'list', search: 'ready' },
    reopen:   { screen: 'index', tree: '4', active: 'index', search: 'ready', restored: '1' },
    regenrun: { screen: 'regenrun', tree: '4', active: 'overview', search: 'ready' },
    regen:    { screen: 'regen', tree: '4', active: 'overview', search: 'ready', regen: '1' },
    unatt:    { screen: 'unatt', tree: '4', active: 'workspace', search: 'ready', regen: '1' }
  };

  function setScreen(id) {
    var target = document.getElementById('s-' + id);
    if (!target) { return false; }
    var screens = document.querySelectorAll('.screen');
    for (var i = 0; i < screens.length; i++) { screens[i].classList.remove('on'); }
    target.classList.add('on');
    return true;
  }

  function markTab(name) {
    var tabs = document.querySelectorAll('.states a');
    for (var j = 0; j < tabs.length; j++) {
      tabs[j].classList.toggle('on', tabs[j].getAttribute('data-go') === name);
    }
  }

  function show(name) {
    var st = S[name];
    if (!st) { return; }
    if (!setScreen(st.screen)) { return; }
    for (var k = 0; k < keys.length; k++) {
      var key = keys[k];
      document.body.setAttribute('data-' + key, st[key] !== undefined ? st[key] : defaults[key]);
    }
    markTab(name);
  }

  /* Previous / Next between overview slides: keep the current topic state */
  function slide(screen) {
    if (!setScreen(screen)) { return; }
    document.body.setAttribute('data-returned', '0');
    document.body.setAttribute('data-restored', '0');
    document.body.setAttribute('data-active', 'overview');
    var search = document.body.getAttribute('data-search');
    var match = '';
    for (var name in S) {
      if (S.hasOwnProperty(name)) {
        var st = S[name];
        if (st.screen === screen && (st.search || 'idle') === search && !st.returned) { match = name; break; }
      }
    }
    markTab(match);
  }

  document.addEventListener('click', function (e) {
    var el = e.target;
    while (el && el !== document.body) {
      if (el.getAttribute && el.getAttribute('data-go')) {
        e.preventDefault();
        show(el.getAttribute('data-go'));
        return;
      }
      if (el.getAttribute && el.getAttribute('data-slide')) {
        e.preventDefault();
        slide(el.getAttribute('data-slide'));
        return;
      }
      if (el.tagName === 'A' && el.getAttribute('href') === '#') { e.preventDefault(); return; }
      el = el.parentNode;
    }
  });

  show('empty');
})();
