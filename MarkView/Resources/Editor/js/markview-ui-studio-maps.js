// UI Studio page runtime: the Google Maps stand-in (BUG-103).
(function (A, config) {
  'use strict';
  if (!A.ready) return;   // no configuration, already installed, or no bridge to MarkView (the first part returned early)
  const { report, surface } = A;
  const { answer: sdkAnswer, at: sdkAt, box: sdkBox, call: sdkCall, later: sdkLater, node: sdkNode, quiet: sdkQuiet, register: sdkRegister } = A.sdk;

  // MARK: Google Maps stand-in

  // The map is a labelled placeholder; markers, info windows, shapes and services accept their calls and keep what the page set
  // on them, geocoding and place searches find nothing, and the events pages wait for (`idle`, `tilesloaded`) are raised.
  var listeners = new WeakMap();
  var values = new WeakMap();

  // The state of an object is made when it is first used: an instance built the classic way, as
  // `Sub.prototype = new google.maps.OverlayView()`, never ran the constructor for itself.
  function mapsValuesOf(object) {
    var state = values.get(object);
    if (!state) { state = {}; values.set(object, state); }
    return state;
  }

  function mapsListen(target, name, fn, once) {
    var all = listeners.get(target);
    if (!all) { all = Object.create(null); listeners.set(target, all); }
    var entry = { fn: fn, once: !!once };
    (all[name] = all[name] || []).push(entry);
    return { remove: function () { var list = all[name] || []; var at = list.indexOf(entry); if (at >= 0) list.splice(at, 1); } };
  }
  function mapsTrigger(target, name, args) {
    var all = listeners.get(target);
    var list = all && all[name];
    (list || []).slice().forEach(function (entry) {
      if (entry.once) { var at = list.indexOf(entry); if (at >= 0) list.splice(at, 1); }
      try { entry.fn.apply(target, args || []); } catch (error) { surface(error); }
    });
  }

  function mapsDomListener(node, name, fn) {
    node.addEventListener(name, fn);
    return { remove: function () { node.removeEventListener(name, fn); } };
  }

  function mapsEvents() {
    return {
      addListener: function (target, name, fn) { return mapsListen(target, name, fn); },
      addListenerOnce: function (target, name, fn) { return mapsListen(target, name, fn, true); },
      addDomListener: mapsDomListener,
      removeListener: function (listener) { if (listener && listener.remove) listener.remove(); },
      clearListeners: function (target, name) { var all = listeners.get(target); if (all) all[name] = []; },
      clearInstanceListeners: function (target) { listeners.delete(target); },
      trigger: function (target, name) { mapsTrigger(target, name, Array.prototype.slice.call(arguments, 2)); }
    };
  }

  function MVCObject() { mapsValuesOf(this); }
  MVCObject.prototype.addListener = function (name, fn) { return mapsListen(this, name, fn); };
  MVCObject.prototype.get = function (name) { return mapsValuesOf(this)[name]; };
  MVCObject.prototype.set = function (name, value) { mapsValuesOf(this)[name] = value; };
  MVCObject.prototype.setValues = function (next) { Object.assign(mapsValuesOf(this), next); };
  MVCObject.prototype.notify = function () {};
  MVCObject.prototype.bindTo = function () {};
  MVCObject.prototype.unbind = function () {};

  // A class whose instances keep options and offer get<Name>/set<Name> for the names given.
  // A position or a center is read back as a LatLng, whether the page gave a LatLng or a {lat, lng} literal.
  function keep(state, field, value) { state[field] = (field === 'position' || field === 'center') && value ? toLatLng(value) : value; }
  function mapsShape(names, extra) {
    function Shape(options) {
      MVCObject.call(this);
      var state = mapsValuesOf(this);
      Object.keys(options || {}).forEach(function (field) { keep(state, field, options[field]); });
    }
    Shape.prototype = Object.create(MVCObject.prototype);
    Shape.prototype.constructor = Shape;
    Shape.prototype.setOptions = function (next) {
      var state = mapsValuesOf(this);
      Object.keys(next || {}).forEach(function (field) { keep(state, field, next[field]); });
    };
    names.forEach(function (name) {
      var field = name.charAt(0).toLowerCase() + name.slice(1);
      Shape.prototype['get' + name] = function () { return mapsValuesOf(this)[field]; };
      Shape.prototype['set' + name] = function (value) { keep(mapsValuesOf(this), field, value); };
    });
    Object.keys((extra && extra.methods) || {}).forEach(function (name) { Shape.prototype[name] = extra.methods[name]; });
    return Shape;
  }

  function LatLng(lat, lng) {
    if (lat && typeof lat === 'object') { lng = lat.lng; lat = lat.lat; }
    this._lat = Number(lat) || 0; this._lng = Number(lng) || 0;
  }
  LatLng.prototype.lat = function () { return this._lat; };
  LatLng.prototype.lng = function () { return this._lng; };
  LatLng.prototype.equals = function (other) { return !!other && other.lat() === this._lat && other.lng() === this._lng; };
  LatLng.prototype.toJSON = function () { return { lat: this._lat, lng: this._lng }; };
  LatLng.prototype.toString = function () { return '(' + this._lat + ', ' + this._lng + ')'; };
  LatLng.prototype.toUrlValue = function () { return this._lat + ',' + this._lng; };
  function toLatLng(value) { return value instanceof LatLng ? value : new LatLng(value); }

  function LatLngBounds(sw, ne) {
    this._points = [];
    if (sw) this.extend(sw);
    if (ne) this.extend(ne);
  }
  LatLngBounds.prototype.extend = function (point) { this._points.push(toLatLng(point)); return this; };
  LatLngBounds.prototype.isEmpty = function () { return this._points.length === 0; };
  function span(bounds, axis) {
    var all = bounds._points.map(function (p) { return p[axis](); });
    return all.length ? [Math.min.apply(null, all), Math.max.apply(null, all)] : [0, 0];
  }
  LatLngBounds.prototype.getSouthWest = function () { return new LatLng(span(this, 'lat')[0], span(this, 'lng')[0]); };
  LatLngBounds.prototype.getNorthEast = function () { return new LatLng(span(this, 'lat')[1], span(this, 'lng')[1]); };
  LatLngBounds.prototype.getCenter = function () {
    var lat = span(this, 'lat'), lng = span(this, 'lng');
    return new LatLng((lat[0] + lat[1]) / 2, (lng[0] + lng[1]) / 2);
  };
  LatLngBounds.prototype.contains = function (point) {
    var p = toLatLng(point), lat = span(this, 'lat'), lng = span(this, 'lng');
    return p.lat() >= lat[0] && p.lat() <= lat[1] && p.lng() >= lng[0] && p.lng() <= lng[1];
  };
  LatLngBounds.prototype.union = function (other) { var self = this; if (other) other._points.forEach(function (p) { self.extend(p); }); return this; };
  LatLngBounds.prototype.toJSON = function () {
    var sw = this.getSouthWest(), ne = this.getNorthEast();
    return { south: sw.lat(), west: sw.lng(), north: ne.lat(), east: ne.lng() };
  };

  function Point(x, y) { this.x = x; this.y = y; }
  function Size(width, height) { this.width = width; this.height = height; }

  function GoogleMap(node, options) {
    MVCObject.call(this);
    var state = mapsValuesOf(this);
    Object.assign(state, options || {});
    state.center = toLatLng(state.center || { lat: 0, lng: 0 });
    state.zoom = state.zoom === undefined ? 8 : state.zoom;
    state.mapTypeId = state.mapTypeId || 'roadmap';
    this.controls = []; this.data = sdkQuiet(); this.mapTypes = sdkQuiet(); this.overlayMapTypes = sdkQuiet();
    var self = this;
    var label = sdkNode('div', {});
    var host = sdkNode('div', { 'data-markview-standin': 'google-maps', style: 'display:block;width:100%;height:100%;min-height:120px' });
    sdkBox(host, 'Simulated map', [label]);
    node.appendChild(host);
    this._label = label;
    this._div = node;
    this._draw();
    sdkLater(function () { mapsTrigger(self, 'tilesloaded'); mapsTrigger(self, 'idle'); }, 30);
  }
  GoogleMap.prototype = Object.create(MVCObject.prototype);
  GoogleMap.prototype.constructor = GoogleMap;
  GoogleMap.prototype._draw = function () {
    var state = mapsValuesOf(this);
    this._label.textContent = state.center.lat().toFixed(4) + ', ' + state.center.lng().toFixed(4) + ' · zoom ' + state.zoom;
  };
  GoogleMap.prototype._changed = function () { var self = this; this._draw(); sdkLater(function () { mapsTrigger(self, 'idle'); }, 30); };
  GoogleMap.prototype.getDiv = function () { return this._div; };
  GoogleMap.prototype.getCenter = function () { return mapsValuesOf(this).center; };
  GoogleMap.prototype.setCenter = function (point) { mapsValuesOf(this).center = toLatLng(point); this._changed(); };
  GoogleMap.prototype.panTo = GoogleMap.prototype.setCenter;
  GoogleMap.prototype.panBy = function () {};
  GoogleMap.prototype.getZoom = function () { return mapsValuesOf(this).zoom; };
  GoogleMap.prototype.setZoom = function (zoom) { mapsValuesOf(this).zoom = zoom; this._changed(); };
  GoogleMap.prototype.getMapTypeId = function () { return mapsValuesOf(this).mapTypeId; };
  GoogleMap.prototype.setMapTypeId = function (id) { mapsValuesOf(this).mapTypeId = id; };
  GoogleMap.prototype.setOptions = function (next) {
    var state = mapsValuesOf(this);
    Object.assign(state, next || {});
    if (next && next.center) state.center = toLatLng(next.center);
    this._changed();
  };
  GoogleMap.prototype.fitBounds = function (bounds) { if (bounds && !bounds.isEmpty()) mapsValuesOf(this).center = bounds.getCenter(); this._changed(); };
  GoogleMap.prototype.getBounds = function () { var c = mapsValuesOf(this).center; return new LatLngBounds(c, c); };
  GoogleMap.prototype.getProjection = function () { return undefined; };
  GoogleMap.prototype.getClickableIcons = function () { return true; };

  var Marker = mapsShape(['Map', 'Position', 'Title', 'Label', 'Icon', 'Visible', 'Draggable', 'Opacity', 'ZIndex', 'Animation', 'Clickable', 'Cursor', 'Shape']);
  // The marker element of the newer API keeps its options as properties.
  function AdvancedMarkerElement(options) { Object.assign(this, options || {}); }
  AdvancedMarkerElement.prototype.addListener = function (name, fn) { return mapsListen(this, name, fn); };
  AdvancedMarkerElement.prototype.addEventListener = function (name, fn) { return mapsListen(this, name, fn); };
  AdvancedMarkerElement.prototype.remove = function () { this.map = null; };
  function PinElement(options) { Object.assign(this, options || {}); this.element = document.createElement('div'); }

  var InfoWindow = mapsShape(['Content', 'Position', 'ZIndex'], {
    methods: {
      open: function (map) { var state = mapsValuesOf(this); state.map = map && map.map ? map.map : map; mapsTrigger(this, 'domready'); },
      close: function () { mapsValuesOf(this).map = null; mapsTrigger(this, 'closeclick'); }
    }
  });

  var Overlay = mapsShape(['Map', 'Path', 'Paths', 'Center', 'Radius', 'Bounds', 'Visible', 'Editable', 'Draggable'], {
    methods: { getPanes: function () { return null; }, getProjection: function () { return null; } }
  });

  // Geocoding answers one simulated address, place searches find nothing, in the callback form and the promise form.
  function component(long, short, types) { return { long_name: long, short_name: short, types: types }; }
  function Geocoder() {}
  Geocoder.prototype.geocode = function (request, callback) {
    var found = [{ formatted_address: request && request.address || '1 Test Street, Test City, CA 94000, USA', place_id: 'markview-simulated-place',
      types: ['street_address'],
      address_components: [component('1', '1', ['street_number']), component('Test Street', 'Test St', ['route']),
        component('Test City', 'Test City', ['locality', 'political']), component('California', 'CA', ['administrative_area_level_1', 'political']),
        component('United States', 'US', ['country', 'political']), component('94000', '94000', ['postal_code'])],
      geometry: { location: new LatLng(0, 0), viewport: new LatLngBounds(new LatLng(0, 0), new LatLng(0, 0)) } }];
    sdkCall(callback, [found, 'OK']);
    return sdkAnswer({ results: found }, 60);
  };
  function emptyService(promised) {
    return function (request, callback) {
      sdkCall(callback, promised === 'predictions' ? [[], 'ZERO_RESULTS'] : [[], 'ZERO_RESULTS', null]);
      var result = {}; result[promised] = [];
      return sdkAnswer(result, 60);
    };
  }
  function PlacesService() {}
  ['findPlaceFromQuery', 'findPlaceFromPhoneNumber', 'nearbySearch', 'textSearch'].forEach(function (name) { PlacesService.prototype[name] = emptyService('results'); });
  PlacesService.prototype.getDetails = function (request, callback) {
    sdkCall(callback, [{ name: 'Simulated place', formatted_address: 'Simulated address', place_id: request && request.placeId || 'markview-simulated-place',
      geometry: { location: new LatLng(0, 0) } }, 'OK']);
  };
  function AutocompleteService() {}
  AutocompleteService.prototype.getPlacePredictions = emptyService('predictions');
  AutocompleteService.prototype.getQueryPredictions = emptyService('predictions');
  // The input offers no suggestions; what was typed is the place once the field changes.
  function Autocomplete(input, options) {
    MVCObject.call(this);
    var self = this;
    this._input = input;
    Object.assign(mapsValuesOf(this), options || {});
    if (input && input.addEventListener) input.addEventListener('change', function () { mapsTrigger(self, 'place_changed'); });
  }
  Autocomplete.prototype = Object.create(MVCObject.prototype);
  Autocomplete.prototype.constructor = Autocomplete;
  Autocomplete.prototype.getPlace = function () {
    var typed = this._input && this._input.value || '';
    return { name: typed || 'Simulated place', formatted_address: typed || 'Simulated address', place_id: 'markview-simulated-place',
      geometry: { location: new LatLng(0, 0) }, address_components: [] };
  };
  ['setBounds', 'setComponentRestrictions', 'setFields', 'setOptions', 'setTypes', 'bindTo'].forEach(function (name) { Autocomplete.prototype[name] = function () {}; });
  Autocomplete.prototype.getBounds = function () { return undefined; };
  function Place(options) { Object.assign(this, options || {}); }
  Place.prototype.fetchFields = function () { return sdkAnswer({ place: this }, 60); };
  Place.searchByText = function () { return sdkAnswer({ places: [] }, 60); };
  Place.searchNearby = Place.searchByText;

  function DirectionsService() {}
  DirectionsService.prototype.route = function (request, callback) {
    if (typeof callback === 'function') { sdkCall(callback, [null, 'ZERO_RESULTS']); return sdkAnswer({ routes: [] }, 60); }
    return Promise.reject(Object.assign(new Error('DIRECTIONS_ROUTE: ZERO_RESULTS (simulated)'), { code: 'ZERO_RESULTS' }));
  };
  function haversine(a, b) {
    var rad = Math.PI / 180, p = toLatLng(a), q = toLatLng(b);
    var dLat = (q.lat() - p.lat()) * rad, dLng = (q.lng() - p.lng()) * rad;
    var h = Math.pow(Math.sin(dLat / 2), 2) + Math.cos(p.lat() * rad) * Math.cos(q.lat() * rad) * Math.pow(Math.sin(dLng / 2), 2);
    return 2 * 6378137 * Math.asin(Math.sqrt(h));
  }

  function DistanceMatrixService() {
    this.getDistanceMatrix = function (request, callback) { sdkCall(callback, [{ rows: [] }, 'ZERO_RESULTS']); return sdkAnswer({ rows: [] }, 60); };
  }

  function mapsGeometry() {
    return { spherical: { computeDistanceBetween: haversine }, encoding: { decodePath: function () { return []; }, encodePath: function () { return ''; } },
      poly: { containsLocation: function () { return false; } } };
  }

  function mapsLibraries() {
    return {
      places: { Autocomplete: Autocomplete, AutocompleteService: AutocompleteService, PlacesService: PlacesService, Place: Place,
        AutocompleteSessionToken: function () {}, PlacesServiceStatus: { OK: 'OK', ZERO_RESULTS: 'ZERO_RESULTS' } },
      marker: { AdvancedMarkerElement: AdvancedMarkerElement, PinElement: PinElement, Marker: Marker },
      geometry: mapsGeometry(),
      visualization: { HeatmapLayer: mapsShape(['Map', 'Data']) }
    };
  }

  function mapsEnumerations() {
    return {
      MapTypeId: { ROADMAP: 'roadmap', SATELLITE: 'satellite', HYBRID: 'hybrid', TERRAIN: 'terrain' },
      ControlPosition: { TOP_LEFT: 1, TOP_CENTER: 2, TOP_RIGHT: 3, LEFT_CENTER: 4, RIGHT_CENTER: 5, BOTTOM_LEFT: 6, BOTTOM_CENTER: 7, BOTTOM_RIGHT: 8 },
      Animation: { BOUNCE: 1, DROP: 2 }, SymbolPath: { CIRCLE: 0, FORWARD_CLOSED_ARROW: 1, FORWARD_OPEN_ARROW: 2, BACKWARD_CLOSED_ARROW: 3, BACKWARD_OPEN_ARROW: 4 },
      GeocoderStatus: { OK: 'OK', ZERO_RESULTS: 'ZERO_RESULTS' }, MapTypeControlStyle: { DEFAULT: 0, HORIZONTAL_BAR: 1, DROPDOWN_MENU: 2 },
      DirectionsStatus: { OK: 'OK', NOT_FOUND: 'NOT_FOUND', ZERO_RESULTS: 'ZERO_RESULTS', INVALID_REQUEST: 'INVALID_REQUEST' },
      UnitSystem: { METRIC: 0, IMPERIAL: 1 }, TravelMode: { DRIVING: 'DRIVING', WALKING: 'WALKING', BICYCLING: 'BICYCLING', TRANSIT: 'TRANSIT' }
    };
  }

  // google.maps.importLibrary('places') and the others: every library comes from the same namespace. A class that is not
  // simulated is a harmless shape, reported once, so the page can go on.
  function mapsMember(target, name) {
    if (name in target) return target[name];
    if (typeof name === 'string' && /^[A-Z]/.test(name)) {
      report('unsupported', 'google.maps.' + name + ' is not simulated; it accepts calls and does nothing.');
      target[name] = mapsShape([]);
      return target[name];
    }
    return undefined;
  }

  function mapsImportLibrary(maps) {
    return function () {
      var merged = Object.assign({}, maps, maps.places, maps.marker, maps.geometry, maps.visualization);
      return Promise.resolve(new Proxy(merged, { get: mapsMember }));
    };
  }

  function installMaps() {
    var google = window.google || (window.google = {});
    // The namespace is filled in place: Google's inline loader keeps a reference to the object it created.
    var maps = google.maps || (google.maps = {});
    maps.event = mapsEvents();
    maps.MVCObject = MVCObject;
    var overlayShapes = ['Polyline', 'Polygon', 'Circle', 'Rectangle', 'GroundOverlay', 'TrafficLayer', 'TransitLayer', 'BicyclingLayer', 'KmlLayer'];
    overlayShapes.forEach(function (name) { maps[name] = mapsShape(['Map', 'Path', 'Paths', 'Center', 'Radius', 'Bounds', 'Visible', 'Editable', 'Draggable']); });
    Object.assign(maps, {
      version: '3.simulated', LatLng: LatLng, LatLngBounds: LatLngBounds, Point: Point, Size: Size, Map: GoogleMap, Marker: Marker,
      InfoWindow: InfoWindow, OverlayView: Overlay, Geocoder: Geocoder, DirectionsService: DirectionsService,
      DirectionsRenderer: mapsShape(['Map', 'Directions']), StreetViewPanorama: mapsShape(['Position', 'Pov', 'Visible']),
      DistanceMatrixService: DistanceMatrixService
    }, mapsEnumerations(), mapsLibraries());
    maps.importLibrary = mapsImportLibrary(maps);
  }

  sdkRegister('google-maps', 'Google Maps — a placeholder map, no tiles; geocoding answers one simulated address, places find nothing',
    function (url) { return sdkAt(url, ['maps.googleapis.com', 'maps.google.com'], /^\/maps\/api\/js\/?$/); }, installMaps);
})(window.__markviewStudioParts, __MARKVIEW_STUDIO_CONFIG__);
