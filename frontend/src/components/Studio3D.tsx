import React, { useEffect, useRef, useState } from 'react';
import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { GLTFExporter } from 'three/examples/jsm/exporters/GLTFExporter.js';
import { OBJExporter } from 'three/examples/jsm/exporters/OBJExporter.js';
import { STLExporter } from 'three/examples/jsm/exporters/STLExporter.js';
import {
  ArrowLeft,
  Circle,
  Download,
  Eraser,
  Grid,
  Move3d,
  RotateCcw,
  Save,
  Scissors,
  Sliders,
  Sparkles,
  Sun,
  Wand2,
} from 'lucide-react';
import { api } from '../api';
import type { EditorState, ScanItem } from '../types';
import {
  buildPresetAsset,
  buildSplatCloudFromGeometry,
  decimateGeometry,
  filterGeometryTriangles,
  geometryToPLYString,
  loadUploadedModelGeometry,
} from '../utils/proceduralModels';
import { MODE_LABELS } from './ScanLibrary';

interface Studio3DProps {
  scan: ScanItem;
  onBack: () => void;
  onSaveEditorState: (scanId: string, state: EditorState) => Promise<void>;
  onToast: (msg: string) => void;
}

type ToolMode = 'orbit' | 'sphere_crop' | 'plane_slice' | 'brush' | 'decimate' | 'transform';
type ShadingMode = 'pbr' | 'clay' | 'wireframe' | 'normals' | 'splat';
type LightPreset = 'studio' | 'warm' | 'cool';

export const Studio3D: React.FC<Studio3DProps> = ({
  scan,
  onBack,
  onSaveEditorState,
  onToast,
}) => {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const [tool, setTool] = useState<ToolMode>('orbit');
  const [shading, setShading] = useState<ShadingMode>(scan.mode === '3dgs' ? 'splat' : 'pbr');
  const [lightPreset, setLightPreset] = useState<LightPreset>('studio');
  const [turntable, setTurntable] = useState(true);
  const [showGrid, setShowGrid] = useState(true);

  const [editorState, setEditorState] = useState<EditorState>(scan.editor_state);
  const [brushRadius, setBrushRadius] = useState(0.28);
  const [decimatePct, setDecimatePct] = useState(100);
  const [meshCounts, setMeshCounts] = useState({ verts: 0, tris: 0 });
  const [historyDepth, setHistoryDepth] = useState(0);
  const [saving, setSaving] = useState(false);
  const [reprocessing, setReprocessing] = useState(false);
  const [outputFiles, setOutputFiles] = useState<string[]>([]);

  useEffect(() => {
    let active = true;
    api
      .getScan(scan.id)
      .then((res) => {
        if (active) setOutputFiles(res.output_files || []);
      })
      .catch(() => {});
    return () => {
      active = false;
    };
  }, [scan.id]);

  // Refs for Three.js scene objects
  const sceneRef = useRef<THREE.Scene | null>(null);
  const cameraRef = useRef<THREE.PerspectiveCamera | null>(null);
  const rendererRef = useRef<THREE.WebGLRenderer | null>(null);
  const controlsRef = useRef<OrbitControls | null>(null);
  const meshRef = useRef<THREE.Mesh | null>(null);
  const splatRef = useRef<THREE.Points | null>(null);
  const baseMaterialRef = useRef<THREE.MeshStandardMaterial | null>(null);
  const originalGeoRef = useRef<THREE.BufferGeometry | null>(null);
  const historyRef = useRef<THREE.BufferGeometry[]>([]);
  const gridRef = useRef<THREE.GridHelper | null>(null);
  const sphereGizmoRef = useRef<THREE.Mesh | null>(null);
  const planeGizmoRef = useRef<THREE.Mesh | null>(null);
  const clipPlaneRef = useRef<THREE.Plane>(new THREE.Plane(new THREE.Vector3(0, 1, 0), 10));
  const lightsRef = useRef<{ key: THREE.DirectionalLight; fill: THREE.DirectionalLight; rim: THREE.DirectionalLight } | null>(null);

  const toolRef = useRef<ToolMode>(tool);
  const brushRadiusRef = useRef<number>(brushRadius);
  const turntableRef = useRef<boolean>(turntable);
  toolRef.current = tool;
  brushRadiusRef.current = brushRadius;
  turntableRef.current = turntable;

  const updateGeometry = (newGeo: THREE.BufferGeometry, pushHistory = true) => {
    const mesh = meshRef.current;
    const scene = sceneRef.current;
    if (!mesh || !scene) return;
    if (pushHistory && mesh.geometry) {
      historyRef.current.push(mesh.geometry.clone());
      if (historyRef.current.length > 15) historyRef.current.shift();
      setHistoryDepth(historyRef.current.length);
    }
    mesh.geometry.dispose();
    mesh.geometry = newGeo;
    const pos = newGeo.getAttribute('position');
    setMeshCounts({ verts: pos.count, tris: Math.floor(pos.count / 3) });

    if (splatRef.current) {
      scene.remove(splatRef.current);
      splatRef.current.geometry.dispose();
    }
    const nextCloud = buildSplatCloudFromGeometry(
      newGeo,
      scan.mode === 'lidar' ? '#2dd4bf' : '#d6d3cb'
    );
    nextCloud.visible = shading === 'splat';
    nextCloud.scale.copy(mesh.scale);
    nextCloud.rotation.copy(mesh.rotation);
    scene.add(nextCloud);
    splatRef.current = nextCloud;
  };

  // Initialize Three.js viewport
  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;

    const scene = new THREE.Scene();
    sceneRef.current = scene;

    const camera = new THREE.PerspectiveCamera(
      42,
      host.clientWidth / Math.max(host.clientHeight, 1),
      0.05,
      100
    );
    camera.position.set(2.9, 1.8, 3.6);
    cameraRef.current = camera;

    const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, preserveDrawingBuffer: true });
    renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    renderer.setSize(host.clientWidth, host.clientHeight);
    renderer.localClippingEnabled = true;
    renderer.toneMapping = THREE.ACESFilmicToneMapping;
    renderer.toneMappingExposure = 1.1;
    host.innerHTML = '';
    host.appendChild(renderer.domElement);
    rendererRef.current = renderer;

    const controls = new OrbitControls(camera, renderer.domElement);
    controls.enableDamping = true;
    controls.dampingFactor = 0.06;
    controls.minDistance = 1.0;
    controls.maxDistance = 14;
    controlsRef.current = controls;

    // Three-point studio lighting
    const ambient = new THREE.HemisphereLight('#d6e4ff', '#1b2029', 0.85);
    scene.add(ambient);

    const key = new THREE.DirectionalLight('#ffffff', 2.1);
    key.position.set(4, 6, 4);
    scene.add(key);

    const fill = new THREE.DirectionalLight('#b7d8ff', 0.9);
    fill.position.set(-5, 2, 3);
    scene.add(fill);

    const rim = new THREE.DirectionalLight('#5eead4', 0.85);
    rim.position.set(0, 3, -5);
    scene.add(rim);
    lightsRef.current = { key, fill, rim };

    // Reference ground grid
    const grid = new THREE.GridHelper(10, 20, '#2dd4bf', '#232a36');
    grid.position.y = -1.32;
    scene.add(grid);
    gridRef.current = grid;

    // Interactive Sphere Crop Gizmo
    const sphereGizmo = new THREE.Mesh(
      new THREE.SphereGeometry(1, 32, 24),
      new THREE.MeshBasicMaterial({
        color: '#14b8a6',
        wireframe: true,
        transparent: true,
        opacity: 0.35,
      })
    );
    sphereGizmo.visible = false;
    scene.add(sphereGizmo);
    sphereGizmoRef.current = sphereGizmo;

    // Interactive Plane Slice Gizmo
    const planeGizmo = new THREE.Mesh(
      new THREE.PlaneGeometry(4.2, 4.2, 8, 8),
      new THREE.MeshBasicMaterial({
        color: '#f59e0b',
        wireframe: true,
        side: THREE.DoubleSide,
        transparent: true,
        opacity: 0.45,
      })
    );
    planeGizmo.visible = false;
    scene.add(planeGizmo);
    planeGizmoRef.current = planeGizmo;

    // Load real uploaded model OR preset procedural scan
    let cancelled = false;
    (async () => {
      const asset = scan.output_file
        ? await loadUploadedModelGeometry(
            `/api/scans/${scan.id}/files/output/${encodeURIComponent(scan.output_file)}`,
            scan.output_file
          )
        : buildPresetAsset(scan.preset_model);

      if (cancelled) return;
      originalGeoRef.current = asset.geometry.clone();
      baseMaterialRef.current = asset.material;

      const mesh = new THREE.Mesh(asset.geometry, asset.material);
      scene.add(mesh);
      meshRef.current = mesh;

      asset.splatCloud.visible = scan.mode === '3dgs';
      mesh.visible = scan.mode !== '3dgs';
      scene.add(asset.splatCloud);
      splatRef.current = asset.splatCloud;

      const pos = asset.geometry.getAttribute('position');
      setMeshCounts({ verts: pos.count, tris: Math.floor(pos.count / 3) });
    })();

    // Brush Eraser raycasting
    const raycaster = new THREE.Raycaster();
    const pointer = new THREE.Vector2();
    let isBrushing = false;

    const eraseAtEvent = (ev: PointerEvent) => {
      const mesh = meshRef.current;
      if (!mesh || !mesh.visible) return;
      const rect = renderer.domElement.getBoundingClientRect();
      pointer.x = ((ev.clientX - rect.left) / rect.width) * 2 - 1;
      pointer.y = -((ev.clientY - rect.top) / rect.height) * 2 + 1;
      raycaster.setFromCamera(pointer, camera);
      const hits = raycaster.intersectObject(mesh, false);
      if (hits.length > 0) {
        const hitLocal = mesh.worldToLocal(hits[0].point.clone());
        const rSq = brushRadiusRef.current * brushRadiusRef.current;
        const filtered = filterGeometryTriangles(mesh.geometry, (cx, cy, cz) => {
          const dx = cx - hitLocal.x;
          const dy = cy - hitLocal.y;
          const dz = cz - hitLocal.z;
          return dx * dx + dy * dy + dz * dz > rSq;
        });
        updateGeometry(filtered, false);
      }
    };

    const onPointerDown = (ev: PointerEvent) => {
      if (toolRef.current === 'brush' && ev.button === 0) {
        if (meshRef.current) {
          historyRef.current.push(meshRef.current.geometry.clone());
          setHistoryDepth(historyRef.current.length);
        }
        isBrushing = true;
        controls.enabled = false;
        eraseAtEvent(ev);
      }
    };
    const onPointerMove = (ev: PointerEvent) => {
      if (isBrushing) eraseAtEvent(ev);
    };
    const onPointerUp = () => {
      if (isBrushing) {
        isBrushing = false;
        controls.enabled = true;
      }
    };

    renderer.domElement.addEventListener('pointerdown', onPointerDown);
    window.addEventListener('pointermove', onPointerMove);
    window.addEventListener('pointerup', onPointerUp);

    const onResize = () => {
      if (!host) return;
      camera.aspect = host.clientWidth / Math.max(host.clientHeight, 1);
      camera.updateProjectionMatrix();
      renderer.setSize(host.clientWidth, host.clientHeight);
    };
    const ro = new ResizeObserver(onResize);
    ro.observe(host);

    let rafId = 0;
    const animate = () => {
      rafId = requestAnimationFrame(animate);
      if (turntableRef.current && toolRef.current === 'orbit') {
        if (meshRef.current) meshRef.current.rotation.y += 0.004;
        if (splatRef.current) splatRef.current.rotation.y += 0.004;
      }
      controls.update();
      renderer.render(scene, camera);
    };
    animate();

    return () => {
      cancelled = true;
      cancelAnimationFrame(rafId);
      ro.disconnect();
      renderer.domElement.removeEventListener('pointerdown', onPointerDown);
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('pointerup', onPointerUp);
      controls.dispose();
      renderer.dispose();
    };
  }, [scan.id]);

  // Sync shading mode & PBR material properties
  useEffect(() => {
    const mesh = meshRef.current;
    const splat = splatRef.current;
    const baseMat = baseMaterialRef.current;
    if (!mesh || !baseMat) return;

    baseMat.roughness = editorState.material.roughness;
    baseMat.metalness = editorState.material.metalness;

    if (shading === 'splat') {
      mesh.visible = false;
      if (splat) splat.visible = true;
      return;
    }

    mesh.visible = true;
    if (splat) splat.visible = false;

    const activeClip = tool === 'plane_slice' ? [clipPlaneRef.current] : [];

    if (shading === 'pbr') {
      baseMat.wireframe = false;
      baseMat.clippingPlanes = activeClip;
      mesh.material = baseMat;
    } else if (shading === 'clay') {
      mesh.material = new THREE.MeshStandardMaterial({
        color: '#b8bec8',
        roughness: 0.72,
        metalness: 0.02,
        side: THREE.DoubleSide,
        clippingPlanes: activeClip,
      });
    } else if (shading === 'wireframe') {
      mesh.material = new THREE.MeshBasicMaterial({
        color: '#2dd4bf',
        wireframe: true,
        clippingPlanes: activeClip,
      });
    } else if (shading === 'normals') {
      mesh.material = new THREE.MeshNormalMaterial({
        side: THREE.DoubleSide,
        clippingPlanes: activeClip,
      });
    }
  }, [shading, editorState.material, tool]);

  // Sync lighting preset & grid
  useEffect(() => {
    if (gridRef.current) gridRef.current.visible = showGrid;
    const lights = lightsRef.current;
    if (!lights) return;
    if (lightPreset === 'studio') {
      lights.key.color.set('#ffffff');
      lights.fill.color.set('#b7d8ff');
      lights.rim.color.set('#5eead4');
    } else if (lightPreset === 'warm') {
      lights.key.color.set('#fff1d6');
      lights.fill.color.set('#fbbf24');
      lights.rim.color.set('#f97316');
    } else {
      lights.key.color.set('#e0f2fe');
      lights.fill.color.set('#38bdf8');
      lights.rim.color.set('#818cf8');
    }
  }, [lightPreset, showGrid]);

  // Sync Sphere Crop & Plane Slice gizmos + Transform
  useEffect(() => {
    const sphere = sphereGizmoRef.current;
    if (sphere) {
      sphere.visible = tool === 'sphere_crop';
      sphere.scale.setScalar(editorState.crop_sphere.radius);
      sphere.position.set(
        editorState.crop_sphere.x,
        editorState.crop_sphere.y,
        editorState.crop_sphere.z
      );
    }

    const plane = planeGizmoRef.current;
    const { axis, offset, flip } = editorState.plane_slice;
    if (plane) {
      plane.visible = tool === 'plane_slice';
      plane.rotation.set(0, 0, 0);
      plane.position.set(0, 0, 0);
      if (axis === 'y') {
        plane.rotation.x = Math.PI / 2;
        plane.position.y = offset;
      } else if (axis === 'x') {
        plane.rotation.y = Math.PI / 2;
        plane.position.x = offset;
      } else {
        plane.position.z = offset;
      }
    }

    const dir = flip ? -1 : 1;
    const normal =
      axis === 'x'
        ? new THREE.Vector3(dir, 0, 0)
        : axis === 'y'
          ? new THREE.Vector3(0, dir, 0)
          : new THREE.Vector3(0, 0, dir);
    clipPlaneRef.current.set(normal, -offset * dir);

    if (meshRef.current) {
      meshRef.current.scale.setScalar(editorState.transform.scale);
      if (!turntable) {
        meshRef.current.rotation.y = (editorState.transform.rotY * Math.PI) / 180;
      }
    }
    if (splatRef.current) {
      splatRef.current.scale.setScalar(editorState.transform.scale);
      if (!turntable) {
        splatRef.current.rotation.y = (editorState.transform.rotY * Math.PI) / 180;
      }
    }
  }, [tool, editorState, turntable]);

  const applySphereCrop = () => {
    const mesh = meshRef.current;
    if (!mesh) return;
    const { x, y, z, radius, invert } = editorState.crop_sphere;
    const rSq = radius * radius;
    const next = filterGeometryTriangles(mesh.geometry, (cx, cy, cz) => {
      const dSq = (cx - x) ** 2 + (cy - y) ** 2 + (cz - z) ** 2;
      return invert ? dSq >= rSq : dSq <= rSq;
    });
    updateGeometry(next, true);
    onToast('Applied Sphere Crop to 3D geometry');
  };

  const applyPlaneSlice = () => {
    const mesh = meshRef.current;
    if (!mesh) return;
    const { axis, offset, flip } = editorState.plane_slice;
    const next = filterGeometryTriangles(mesh.geometry, (cx, cy, cz) => {
      const v = axis === 'x' ? cx : axis === 'y' ? cy : cz;
      return flip ? v <= offset : v >= offset;
    });
    updateGeometry(next, true);
    onToast('Applied Plane Slice to 3D geometry');
  };

  const applyDecimation = () => {
    if (!originalGeoRef.current) return;
    const simplified = decimateGeometry(originalGeoRef.current, decimatePct / 100);
    updateGeometry(simplified, true);
    onToast(`Decimated mesh to ${Math.floor(simplified.getAttribute('position').count / 3).toLocaleString()} tris`);
  };

  const handleUndo = () => {
    const prev = historyRef.current.pop();
    if (!prev) return;
    setHistoryDepth(historyRef.current.length);
    updateGeometry(prev, false);
  };

  const handleResetMesh = () => {
    if (!originalGeoRef.current) return;
    historyRef.current = [];
    setHistoryDepth(0);
    setDecimatePct(100);
    updateGeometry(originalGeoRef.current.clone(), false);
    onToast('Restored original reconstructed mesh');
  };

  const triggerDownload = (blob: Blob, filename: string) => {
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = filename;
    a.click();
    URL.revokeObjectURL(url);
  };

  const exportAsset = (format: 'glb' | 'obj' | 'stl' | 'ply') => {
    const mesh = meshRef.current;
    if (!mesh) return;
    const safeName = scan.title.toLowerCase().replace(/[^a-z0-9]+/g, '_');

    if (format === 'glb') {
      const exporter = new GLTFExporter();
      exporter.parse(
        mesh,
        (result) => {
          if (result instanceof ArrayBuffer) {
            triggerDownload(new Blob([result], { type: 'model/gltf-binary' }), `${safeName}.glb`);
            onToast(`Exported ${safeName}.glb`);
          }
        },
        () => onToast('GLB export failed'),
        { binary: true }
      );
    } else if (format === 'obj') {
      const exporter = new OBJExporter();
      const text = exporter.parse(mesh);
      triggerDownload(new Blob([text], { type: 'text/plain' }), `${safeName}.obj`);
      onToast(`Exported ${safeName}.obj`);
    } else if (format === 'stl') {
      const exporter = new STLExporter();
      const stl = exporter.parse(mesh, { binary: true });
      triggerDownload(new Blob([stl], { type: 'application/octet-stream' }), `${safeName}.stl`);
      onToast(`Exported ${safeName}.stl`);
    } else if (format === 'ply') {
      const plyText = geometryToPLYString(mesh.geometry);
      triggerDownload(new Blob([plyText], { type: 'text/plain' }), `${safeName}.ply`);
      onToast(`Exported ${safeName}.ply`);
    }
  };

  const handleSave = async () => {
    setSaving(true);
    try {
      await onSaveEditorState(scan.id, editorState);
      onToast('Saved editor adjustments to project');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div className="studio-shell">
      {/* Left Tool Rail */}
      <div className="studio-toolrail" role="toolbar" aria-label="3D Editing Tools">
        <button
          type="button"
          className="tool-btn"
          title="Back to Scan Library"
          onClick={onBack}
        >
          <ArrowLeft size={18} />
        </button>

        <div style={{ width: 26, height: 1, background: 'var(--border-subtle)', margin: '2px 0' }} />

        {(
          [
            { id: 'orbit', label: 'Orbit & Inspect', icon: <Move3d size={18} /> },
            { id: 'sphere_crop', label: 'Sphere Crop Tool', icon: <Circle size={18} /> },
            { id: 'plane_slice', label: 'Plane Slice Tool', icon: <Scissors size={18} /> },
            { id: 'brush', label: 'Brush Eraser Tool', icon: <Eraser size={18} /> },
            { id: 'decimate', label: 'Decimation & Retopo', icon: <Sliders size={18} /> },
          ] as { id: ToolMode; label: string; icon: React.ReactNode }[]
        ).map((item) => (
          <button
            key={item.id}
            id={`tool-${item.id}`}
            type="button"
            className={`tool-btn ${tool === item.id ? 'active' : ''}`}
            title={item.label}
            onClick={() => {
              setTool(item.id);
              if (item.id === 'brush' && shading === 'splat') setShading('pbr');
              if (item.id !== 'orbit') setTurntable(false);
            }}
          >
            {item.icon}
          </button>
        ))}

        <div style={{ marginTop: 'auto', display: 'flex', flexDirection: 'column', gap: 6 }}>
          <button
            type="button"
            className="tool-btn"
            title="Undo geometry edit"
            disabled={historyDepth === 0}
            onClick={handleUndo}
          >
            <RotateCcw size={17} />
          </button>
        </div>
      </div>

      {/* Center WebGL Viewport */}
      <div className="studio-viewport-wrap">
        <div ref={hostRef} className="studio-canvas-host" />

        {/* Top Viewport HUD */}
        <div className="viewport-hud-top">
          <div className="hud-group" role="group" aria-label="Shading Modes">
            {(
              [
                { id: 'pbr', label: 'PBR' },
                { id: 'clay', label: 'Clay' },
                { id: 'wireframe', label: 'Wire' },
                { id: 'normals', label: 'Normals' },
                { id: 'splat', label: '3DGS Splat' },
              ] as { id: ShadingMode; label: string }[]
            ).map((m) => (
              <button
                key={m.id}
                id={`shading-${m.id}`}
                type="button"
                className={`hud-btn ${shading === m.id ? 'active' : ''}`}
                onClick={() => setShading(m.id)}
              >
                {m.id === 'splat' && <Sparkles size={12} />}
                {m.label}
              </button>
            ))}
          </div>

          <div className="hud-group">
            <button
              type="button"
              className={`hud-btn ${turntable ? 'active' : ''}`}
              onClick={() => setTurntable((t) => !t)}
            >
              Turntable
            </button>
            <button
              type="button"
              className={`hud-btn ${showGrid ? 'active' : ''}`}
              onClick={() => setShowGrid((g) => !g)}
            >
              <Grid size={13} /> Grid
            </button>
            <button
              type="button"
              className="hud-btn"
              onClick={() =>
                setLightPreset((p) => (p === 'studio' ? 'warm' : p === 'warm' ? 'cool' : 'studio'))
              }
              title="Cycle environment lighting"
            >
              <Sun size={13} /> {lightPreset.charAt(0).toUpperCase() + lightPreset.slice(1)}
            </button>
          </div>
        </div>

        {/* Bottom Telemetry HUD */}
        <div className="viewport-hud-bottom">
          <div className="telemetry-strip">
            <span className={`mode-tag mode-${scan.mode}`}>{MODE_LABELS[scan.mode]}</span>
            <span>
              <strong>{meshCounts.tris.toLocaleString()}</strong> tris
            </span>
            <span>
              <strong>{meshCounts.verts.toLocaleString()}</strong> verts
            </span>
            <span>
              Tool: <strong>{tool.replace('_', ' ')}</strong>
            </span>
          </div>

          {tool === 'brush' && (
            <div className="telemetry-strip" style={{ borderColor: 'rgba(20,184,166,0.45)', color: '#5eead4' }}>
              Click &amp; drag directly on the 3D surface to erase unwanted geometry
            </div>
          )}
        </div>
      </div>

      {/* Right Studio Inspector */}
      <aside className="studio-inspector">
        {/* Contextual Tool Controls */}
        <div className="inspector-section">
          <h3>
            <span>
              {tool === 'sphere_crop'
                ? 'Sphere Crop'
                : tool === 'plane_slice'
                  ? 'Plane Slice'
                  : tool === 'brush'
                    ? 'Brush Mask Eraser'
                    : tool === 'decimate'
                      ? 'Mesh Decimation'
                      : 'Transform & Alignment'}
            </span>
            <button type="button" className="btn btn-ghost btn-sm" onClick={handleResetMesh}>
              Reset Mesh
            </button>
          </h3>

          {tool === 'sphere_crop' && (
            <>
              <div className="range-row">
                <div className="range-head">
                  <span>Radius</span>
                  <span>{editorState.crop_sphere.radius.toFixed(2)} m</span>
                </div>
                <input
                  type="range"
                  min={0.4}
                  max={3.0}
                  step={0.05}
                  value={editorState.crop_sphere.radius}
                  onChange={(e) =>
                    setEditorState((s) => ({
                      ...s,
                      crop_sphere: { ...s.crop_sphere, radius: Number(e.target.value) },
                    }))
                  }
                />
              </div>
              <div className="range-row">
                <div className="range-head">
                  <span>Center Y</span>
                  <span>{editorState.crop_sphere.y.toFixed(2)}</span>
                </div>
                <input
                  type="range"
                  min={-1.5}
                  max={1.5}
                  step={0.05}
                  value={editorState.crop_sphere.y}
                  onChange={(e) =>
                    setEditorState((s) => ({
                      ...s,
                      crop_sphere: { ...s.crop_sphere, y: Number(e.target.value) },
                    }))
                  }
                />
              </div>
              <div className="toggle-row" style={{ paddingTop: 2 }}>
                <span className="toggle-title">Keep Outside Sphere</span>
                <button
                  type="button"
                  className={`switch ${editorState.crop_sphere.invert ? 'on' : ''}`}
                  onClick={() =>
                    setEditorState((s) => ({
                      ...s,
                      crop_sphere: { ...s.crop_sphere, invert: !s.crop_sphere.invert },
                    }))
                  }
                >
                  <span className="switch-thumb" />
                </button>
              </div>
              <button
                type="button"
                className="btn btn-primary btn-sm"
                style={{ width: '100%', marginTop: 10 }}
                onClick={applySphereCrop}
              >
                Apply Sphere Crop
              </button>
            </>
          )}

          {tool === 'plane_slice' && (
            <>
              <div className="field-group">
                <span className="field-label">Slice Axis</span>
                <div className="segmented" style={{ gridTemplateColumns: 'repeat(3, 1fr)' }}>
                  {(['x', 'y', 'z'] as const).map((axis) => (
                    <button
                      key={axis}
                      type="button"
                      className={editorState.plane_slice.axis === axis ? 'active' : ''}
                      onClick={() =>
                        setEditorState((s) => ({
                          ...s,
                          plane_slice: { ...s.plane_slice, axis },
                        }))
                      }
                    >
                      {axis.toUpperCase()}-Axis
                    </button>
                  ))}
                </div>
              </div>
              <div className="range-row">
                <div className="range-head">
                  <span>Plane Offset</span>
                  <span>{editorState.plane_slice.offset.toFixed(2)} m</span>
                </div>
                <input
                  type="range"
                  min={-1.8}
                  max={1.8}
                  step={0.04}
                  value={editorState.plane_slice.offset}
                  onChange={(e) =>
                    setEditorState((s) => ({
                      ...s,
                      plane_slice: { ...s.plane_slice, offset: Number(e.target.value) },
                    }))
                  }
                />
              </div>
              <div className="toggle-row" style={{ paddingTop: 2 }}>
                <span className="toggle-title">Flip Cut Direction</span>
                <button
                  type="button"
                  className={`switch ${editorState.plane_slice.flip ? 'on' : ''}`}
                  onClick={() =>
                    setEditorState((s) => ({
                      ...s,
                      plane_slice: { ...s.plane_slice, flip: !s.plane_slice.flip },
                    }))
                  }
                >
                  <span className="switch-thumb" />
                </button>
              </div>
              <button
                type="button"
                className="btn btn-primary btn-sm"
                style={{ width: '100%', marginTop: 10 }}
                onClick={applyPlaneSlice}
              >
                Apply Plane Slice
              </button>
            </>
          )}

          {tool === 'brush' && (
            <div className="range-row">
              <div className="range-head">
                <span>Brush Radius</span>
                <span>{brushRadius.toFixed(2)} m</span>
              </div>
              <input
                type="range"
                min={0.08}
                max={0.75}
                step={0.02}
                value={brushRadius}
                onChange={(e) => setBrushRadius(Number(e.target.value))}
              />
            </div>
          )}

          {tool === 'decimate' && (
            <>
              <div className="range-row">
                <div className="range-head">
                  <span>Detail Retention</span>
                  <span>{decimatePct}%</span>
                </div>
                <input
                  type="range"
                  min={15}
                  max={100}
                  step={5}
                  value={decimatePct}
                  onChange={(e) => setDecimatePct(Number(e.target.value))}
                />
              </div>
              <button
                type="button"
                className="btn btn-primary btn-sm"
                style={{ width: '100%' }}
                onClick={applyDecimation}
              >
                Apply Mesh Decimation
              </button>
            </>
          )}

          {tool === 'orbit' && (
            <>
              <div className="range-row">
                <div className="range-head">
                  <span>Metric Scale</span>
                  <span>{editorState.transform.scale.toFixed(2)}×</span>
                </div>
                <input
                  type="range"
                  min={0.4}
                  max={2.2}
                  step={0.05}
                  value={editorState.transform.scale}
                  onChange={(e) =>
                    setEditorState((s) => ({
                      ...s,
                      transform: { ...s.transform, scale: Number(e.target.value) },
                    }))
                  }
                />
              </div>
              <div className="range-row">
                <div className="range-head">
                  <span>Yaw Rotation</span>
                  <span>{editorState.transform.rotY}°</span>
                </div>
                <input
                  type="range"
                  min={-180}
                  max={180}
                  step={5}
                  value={editorState.transform.rotY}
                  onChange={(e) => {
                    setTurntable(false);
                    setEditorState((s) => ({
                      ...s,
                      transform: { ...s.transform, rotY: Number(e.target.value) },
                    }));
                  }}
                />
              </div>
            </>
          )}
        </div>

        {/* PBR Material Controls */}
        <div className="inspector-section">
          <h3>PBR Material Inspector</h3>
          <div className="range-row">
            <div className="range-head">
              <span>Roughness</span>
              <span>{editorState.material.roughness.toFixed(2)}</span>
            </div>
            <input
              type="range"
              min={0.05}
              max={1.0}
              step={0.02}
              value={editorState.material.roughness}
              onChange={(e) =>
                setEditorState((s) => ({
                  ...s,
                  material: { ...s.material, roughness: Number(e.target.value) },
                }))
              }
            />
          </div>
          <div className="range-row" style={{ marginBottom: 0 }}>
            <div className="range-head">
              <span>Metalness</span>
              <span>{editorState.material.metalness.toFixed(2)}</span>
            </div>
            <input
              type="range"
              min={0}
              max={1.0}
              step={0.02}
              value={editorState.material.metalness}
              onChange={(e) =>
                setEditorState((s) => ({
                  ...s,
                  material: { ...s.material, metalness: Number(e.target.value) },
                }))
              }
            />
          </div>
        </div>

        {/* Export & Step 3A Pro Post-Processing Panel */}
        <div className="inspector-section">
          <h3>Export Edited 3D Asset</h3>
          <div className="export-grid">
            {(['glb', 'obj', 'stl', 'ply'] as const).map((fmt) => (
              <button
                key={fmt}
                id={`export-${fmt}-btn`}
                type="button"
                className="btn btn-sm"
                onClick={() => exportAsset(fmt)}
              >
                <Download size={13} /> .{fmt.toUpperCase()}
              </button>
            ))}
          </div>

          <button
            id="blender-reprocess-btn"
            type="button"
            className="btn btn-sm"
            style={{ width: '100%', marginTop: 10 }}
            disabled={reprocessing}
            onClick={async () => {
              setReprocessing(true);
              try {
                await api.reprocessScan(scan.id, {
                  quad_retopology: true,
                  target_polycount: scan.settings.target_polycount || 40000,
                  generate_pbr: true,
                  texture_resolution: scan.settings.texture_resolution || '4k',
                  export_formats: ['glb', 'usdz', 'fbx', 'obj', 'stl', 'ply'],
                });
                onToast('Queued Blender Quad Retopo, PBR Bake & USDZ/FBX export');
              } catch {
                onToast('Could not queue Blender post-process');
              } finally {
                setReprocessing(false);
              }
            }}
          >
            <Wand2 size={13} color="var(--accent-text)" />
            {reprocessing ? 'Queueing Blender...' : 'Quad Retopo + PBR Bake (USDZ/FBX)'}
          </button>

          {outputFiles.some((f) => f.endsWith('.usdz')) && (
            <a
              rel="ar"
              href={`/api/scans/${scan.id}/files/output/${encodeURIComponent(
                outputFiles.find((f) => f.endsWith('.usdz'))!
              )}`}
              className="btn btn-sm"
              style={{
                width: '100%',
                marginTop: 8,
                textDecoration: 'none',
                borderColor: 'var(--accent)',
                color: 'var(--accent-text)',
              }}
            >
              <Sparkles size={13} /> Open in iPhone AR Quick Look (.USDZ)
            </a>
          )}

          {outputFiles.length > 0 && (
            <div style={{ marginTop: 10 }}>
              <div style={{ fontSize: 11, color: 'var(--text-muted)', marginBottom: 6 }}>
                Worker Exports &amp; PBR Maps
              </div>
              <div style={{ display: 'flex', flexWrap: 'wrap', gap: 5 }}>
                {outputFiles.map((fname) => (
                  <a
                    key={fname}
                    href={`/api/scans/${scan.id}/files/output/${encodeURIComponent(fname)}`}
                    download={fname}
                    className="format-chip"
                    style={{ textDecoration: 'none' }}
                  >
                    {fname}
                  </a>
                ))}
              </div>
            </div>
          )}

          <button
            type="button"
            className="btn btn-primary"
            style={{ width: '100%', marginTop: 12 }}
            disabled={saving}
            onClick={handleSave}
          >
            <Save size={14} /> {saving ? 'Saving...' : 'Save Studio Edits'}
          </button>
        </div>

        {/* Scan Info */}
        <div className="inspector-section" style={{ borderBottom: 'none' }}>
          <h3>Scan Metadata</h3>
          <div style={{ display: 'grid', gap: 6, fontSize: 12, color: 'var(--text-secondary)' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <span>Texture</span>
              <strong style={{ color: 'var(--text-primary)', fontFamily: 'var(--font-mono)' }}>
                {scan.stats?.texture_size || scan.settings.texture_resolution.toUpperCase()}
              </strong>
            </div>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <span>Topology</span>
              <strong style={{ color: 'var(--text-primary)' }}>
                {scan.stats?.topology || 'Mesh'}
              </strong>
            </div>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <span>Inputs</span>
              <strong style={{ color: 'var(--text-primary)', fontFamily: 'var(--font-mono)' }}>
                {scan.input_count} {scan.input_type}
              </strong>
            </div>
            <div style={{ display: 'flex', justifyContent: 'space-between' }}>
              <span>AI Masking</span>
              <strong style={{ color: 'var(--text-primary)' }}>
                {scan.settings.ai_masking ? 'Enabled' : 'Off'}
              </strong>
            </div>
          </div>
        </div>
      </aside>
    </div>
  );
};
