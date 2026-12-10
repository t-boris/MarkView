// Three.js + OrbitControls for MarkView's 3D Code Organism view in X-Ray (DEC-005).
// Built by build.sh into MarkView/Resources/Editor/vendor/js/three.bundle.js
// and exposed as the global `MVThree` (with `THREE` alias) so the view runs offline inside WKWebView.
import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';

(() => {
  const api = Object.assign({}, THREE, { OrbitControls });
  window.MVThree = api;
  window.THREE = api;
})();
