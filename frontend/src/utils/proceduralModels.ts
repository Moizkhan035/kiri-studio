import * as THREE from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { OBJLoader } from 'three/examples/jsm/loaders/OBJLoader.js';
import { PLYLoader } from 'three/examples/jsm/loaders/PLYLoader.js';
import { STLLoader } from 'three/examples/jsm/loaders/STLLoader.js';
import { mergeGeometries } from 'three/examples/jsm/utils/BufferGeometryUtils.js';

function createStoneTexture(): THREE.CanvasTexture {
  const size = 512;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d')!;
  ctx.fillStyle = '#c8bfb0';
  ctx.fillRect(0, 0, size, size);

  for (let i = 0; i < 4200; i++) {
    const x = Math.random() * size;
    const y = Math.random() * size;
    const r = 1 + Math.random() * 6;
    const v = 165 + Math.floor(Math.random() * 55);
    ctx.fillStyle = `rgba(${v}, ${v - 8}, ${v - 18}, 0.16)`;
    ctx.beginPath();
    ctx.arc(x, y, r, 0, Math.PI * 2);
    ctx.fill();
  }
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = THREE.RepeatWrapping;
  tex.wrapT = THREE.RepeatWrapping;
  return tex;
}

function createGlazeTexture(): THREE.CanvasTexture {
  const size = 512;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d')!;
  const grad = ctx.createLinearGradient(0, 0, 0, size);
  grad.addColorStop(0, '#5a3022');
  grad.addColorStop(0.35, '#3b1e16');
  grad.addColorStop(0.7, '#221310');
  grad.addColorStop(1, '#170e0c');
  ctx.fillStyle = grad;
  ctx.fillRect(0, 0, size, size);

  for (let i = 0; i < 160; i++) {
    const x = Math.random() * size;
    ctx.fillStyle = `rgba(180, 108, 70, ${0.04 + Math.random() * 0.08})`;
    ctx.fillRect(x, 0, 2 + Math.random() * 14, size);
  }
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  return tex;
}

function normalizeGeometry(geo: THREE.BufferGeometry): THREE.BufferGeometry {
  const nonIndexed = geo.index ? geo.toNonIndexed() : geo.clone();
  if (!nonIndexed.getAttribute('normal')) {
    nonIndexed.computeVertexNormals();
  }
  if (!nonIndexed.getAttribute('uv')) {
    const count = nonIndexed.getAttribute('position').count;
    nonIndexed.setAttribute('uv', new THREE.BufferAttribute(new Float32Array(count * 2), 2));
  }
  // Keep consistent attribute set so mergeGeometries never fails
  const cleaned = new THREE.BufferGeometry();
  cleaned.setAttribute('position', nonIndexed.getAttribute('position'));
  cleaned.setAttribute('normal', nonIndexed.getAttribute('normal'));
  cleaned.setAttribute('uv', nonIndexed.getAttribute('uv'));
  return cleaned;
}

function buildSculptBustGeometry(): THREE.BufferGeometry {
  const parts: THREE.BufferGeometry[] = [];

  // Pedestal base
  const base = new THREE.CylinderGeometry(0.68, 0.82, 0.24, 48);
  base.translate(0, -1.18, 0);
  parts.push(normalizeGeometry(base));

  // Draped chest / shoulders
  const torso = new THREE.SphereGeometry(0.92, 48, 36);
  torso.scale(1.18, 0.72, 0.68);
  torso.translate(0, -0.52, 0);
  // Sculpt subtle drapery folds
  const tPos = torso.getAttribute('position');
  for (let i = 0; i < tPos.count; i++) {
    const x = tPos.getX(i);
    const y = tPos.getY(i);
    const z = tPos.getZ(i);
    const fold = Math.sin(x * 7.5 + y * 5.0) * 0.032 + Math.cos(x * 4.2 - y * 6.0) * 0.02;
    tPos.setXYZ(i, x, y, z + (z > 0 ? fold : fold * 0.4));
  }
  torso.computeVertexNormals();
  parts.push(normalizeGeometry(torso));

  // Neck
  const neck = new THREE.CylinderGeometry(0.24, 0.3, 0.44, 32);
  neck.translate(0, 0.14, -0.02);
  parts.push(normalizeGeometry(neck));

  // Head with subtle facial relief
  const head = new THREE.SphereGeometry(0.46, 56, 44);
  head.scale(0.84, 1.12, 0.94);
  const hPos = head.getAttribute('position');
  for (let i = 0; i < hPos.count; i++) {
    const x = hPos.getX(i);
    const y = hPos.getY(i);
    const z = hPos.getZ(i);
    let dz = 0;
    // Brow ridge & curls
    if (y > 0.12) {
      dz += (Math.sin(x * 18) * Math.cos(y * 16) * Math.sin(z * 14)) * 0.025;
    }
    // Nose bridge
    if (z > 0.25 && Math.abs(x) < 0.09 && y > -0.14 && y < 0.15) {
      dz += (0.09 - Math.abs(x)) * 0.75;
    }
    // Chin / beard relief
    if (z > 0.12 && y < -0.15) {
      dz += Math.sin(x * 20) * 0.014 + 0.03;
    }
    hPos.setXYZ(i, x, y, z + dz);
  }
  head.translate(0, 0.68, 0.02);
  head.computeVertexNormals();
  parts.push(normalizeGeometry(head));

  // Clasp brooch on shoulder
  const clasp = new THREE.TorusGeometry(0.11, 0.035, 16, 28);
  clasp.rotateY(0.4);
  clasp.translate(-0.46, -0.14, 0.48);
  parts.push(normalizeGeometry(clasp));

  const merged = mergeGeometries(parts, false);
  merged.center();
  return merged;
}

function buildCeramicVesselGeometry(): THREE.BufferGeometry {
  const points: THREE.Vector2[] = [];
  const profile: [number, number][] = [
    [0.01, -1.2],
    [0.52, -1.2],
    [0.58, -1.08],
    [0.62, -0.82],
    [0.86, -0.35],
    [0.94, 0.15],
    [0.78, 0.56],
    [0.48, 0.84],
    [0.45, 1.05],
    [0.62, 1.24],
    [0.56, 1.28],
    [0.39, 1.06],
    [0.41, 0.82],
  ];
  for (const [x, y] of profile) {
    points.push(new THREE.Vector2(x, y));
  }
  const lathe = new THREE.LatheGeometry(points, 96);
  lathe.center();
  lathe.computeVertexNormals();
  return normalizeGeometry(lathe);
}

function buildSneakerGeometry(): THREE.BufferGeometry {
  const parts: THREE.BufferGeometry[] = [];

  // Midsole / sculpted lugged outsole
  const sole = new THREE.BoxGeometry(2.35, 0.34, 0.92, 24, 6, 12);
  const sPos = sole.getAttribute('position');
  for (let i = 0; i < sPos.count; i++) {
    let x = sPos.getX(i);
    let y = sPos.getY(i);
    let z = sPos.getZ(i);
    // Taper toe box and heel
    const t = (x + 1.175) / 2.35;
    const widthScale = 0.72 + Math.sin(t * Math.PI) * 0.35;
    z *= widthScale;
    // Slight rocker curve at toe
    if (x > 0.45) {
      y += Math.pow(x - 0.45, 2) * 0.28;
    }
    // Lug treads on bottom
    if (y < -0.12) {
      y -= Math.abs(Math.sin(x * 16)) * 0.045;
    }
    sPos.setXYZ(i, x, y, z);
  }
  sole.translate(0, -0.45, 0);
  sole.computeVertexNormals();
  parts.push(normalizeGeometry(sole));

  // Upper body
  const upper = new THREE.SphereGeometry(0.95, 48, 32);
  upper.scale(1.18, 0.52, 0.45);
  const uPos = upper.getAttribute('position');
  for (let i = 0; i < uPos.count; i++) {
    let x = uPos.getX(i);
    let y = uPos.getY(i);
    let z = uPos.getZ(i);
    if (y < -0.1) y = -0.1;
    // Raise heel collar
    if (x < -0.2) {
      y += (-x - 0.2) * 0.45;
    }
    uPos.setXYZ(i, x, y, z);
  }
  upper.translate(-0.04, -0.18, 0);
  upper.computeVertexNormals();
  parts.push(normalizeGeometry(upper));

  // Ankle collar ring
  const collar = new THREE.TorusGeometry(0.34, 0.09, 16, 36);
  collar.rotateX(Math.PI / 2);
  collar.rotateZ(-0.22);
  collar.scale(1.15, 1.0, 0.85);
  collar.translate(-0.58, 0.34, 0);
  parts.push(normalizeGeometry(collar));

  // Tongue
  const tongue = new THREE.BoxGeometry(0.45, 0.36, 0.38, 8, 8, 8);
  tongue.rotateZ(-0.55);
  tongue.translate(-0.06, 0.3, 0);
  parts.push(normalizeGeometry(tongue));

  const merged = mergeGeometries(parts, false);
  merged.center();
  return merged;
}

function buildLidarRoomGeometry(): THREE.BufferGeometry {
  const parts: THREE.BufferGeometry[] = [];
  const addBox = (w: number, h: number, d: number, x: number, y: number, z: number) => {
    const b = new THREE.BoxGeometry(w, h, d, 6, 4, 6);
    b.translate(x, y, z);
    parts.push(normalizeGeometry(b));
  };

  // Floor slab
  addBox(3.4, 0.14, 3.4, 0, -1.0, 0);
  // Left & Back cutaway walls
  addBox(0.14, 2.0, 3.4, -1.63, 0.05, 0);
  addBox(3.4, 2.0, 0.14, 0, 0.05, -1.63);
  // Loft mezzanine platform
  addBox(1.5, 0.12, 3.2, -0.82, 0.18, 0);
  // Desk
  addBox(1.1, 0.07, 0.58, -0.82, -0.35, 0.72);
  addBox(0.06, 0.58, 0.52, -1.3, -0.66, 0.72);
  addBox(0.06, 0.58, 0.52, -0.34, -0.66, 0.72);
  // Monitor
  addBox(0.48, 0.3, 0.04, -0.82, -0.1, 0.65);
  // Sofa
  addBox(1.25, 0.28, 0.65, 0.65, -0.78, 0.75);
  addBox(1.25, 0.45, 0.16, 0.65, -0.5, 1.02);
  // Bookshelf
  addBox(0.95, 1.35, 0.32, 0.72, -0.25, -1.32);
  // Stairs
  for (let i = 0; i < 6; i++) {
    addBox(0.45, 0.07, 0.22, 0.25 + i * 0.16, -0.82 + i * 0.17, -0.35);
  }

  const merged = mergeGeometries(parts, false);
  merged.center();
  return merged;
}

export interface BuiltScanAsset {
  geometry: THREE.BufferGeometry;
  material: THREE.MeshStandardMaterial;
  splatCloud: THREE.Points;
}

export function buildPresetAsset(preset: string | null): BuiltScanAsset {
  let geometry: THREE.BufferGeometry;
  let material: THREE.MeshStandardMaterial;

  if (preset === 'ceramic_vessel') {
    geometry = buildCeramicVesselGeometry();
    material = new THREE.MeshStandardMaterial({
      map: createGlazeTexture(),
      roughness: 0.16,
      metalness: 0.28,
      side: THREE.DoubleSide,
    });
  } else if (preset === 'splat_artifact') {
    geometry = buildSneakerGeometry();
    material = new THREE.MeshStandardMaterial({
      color: new THREE.Color('#6b7265'),
      roughness: 0.74,
      metalness: 0.05,
      side: THREE.DoubleSide,
    });
  } else if (preset === 'lidar_room') {
    geometry = buildLidarRoomGeometry();
    material = new THREE.MeshStandardMaterial({
      color: new THREE.Color('#667788'),
      roughness: 0.62,
      metalness: 0.1,
      side: THREE.DoubleSide,
    });
  } else {
    geometry = buildSculptBustGeometry();
    material = new THREE.MeshStandardMaterial({
      map: createStoneTexture(),
      roughness: 0.56,
      metalness: 0.04,
      side: THREE.DoubleSide,
    });
  }

  const splatCloud = buildSplatCloudFromGeometry(geometry, preset === 'lidar_room' ? '#2dd4bf' : '#d6d3cb');
  return { geometry, material, splatCloud };
}

export function buildSplatCloudFromGeometry(
  geometry: THREE.BufferGeometry,
  tintHex = '#cbd5e1'
): THREE.Points {
  const pos = geometry.getAttribute('position');
  const count = pos.count;
  const positions = new Float32Array(count * 3);
  const colors = new Float32Array(count * 3);
  const baseColor = new THREE.Color(tintHex);

  for (let i = 0; i < count; i++) {
    const x = pos.getX(i);
    const y = pos.getY(i);
    const z = pos.getZ(i);
    positions[i * 3] = x + (Math.random() - 0.5) * 0.012;
    positions[i * 3 + 1] = y + (Math.random() - 0.5) * 0.012;
    positions[i * 3 + 2] = z + (Math.random() - 0.5) * 0.012;

    const shade = 0.72 + ((y + 1.4) / 2.8) * 0.35;
    colors[i * 3] = Math.min(1, baseColor.r * shade);
    colors[i * 3 + 1] = Math.min(1, baseColor.g * shade);
    colors[i * 3 + 2] = Math.min(1, baseColor.b * shade);
  }

  const cloudGeo = new THREE.BufferGeometry();
  cloudGeo.setAttribute('position', new THREE.BufferAttribute(positions, 3));
  cloudGeo.setAttribute('color', new THREE.BufferAttribute(colors, 3));

  const cloudMat = new THREE.PointsMaterial({
    size: 0.032,
    vertexColors: true,
    transparent: true,
    opacity: 0.9,
    sizeAttenuation: true,
  });

  return new THREE.Points(cloudGeo, cloudMat);
}

export async function loadUploadedModelGeometry(url: string, filename: string): Promise<BuiltScanAsset> {
  const ext = filename.split('.').pop()?.toLowerCase() || '';
  const geometries: THREE.BufferGeometry[] = [];
  let loadedMaterial: THREE.MeshStandardMaterial | null = null;

  if (ext === 'glb' || ext === 'gltf') {
    const loader = new GLTFLoader();
    const gltf = await loader.loadAsync(url);
    gltf.scene.updateMatrixWorld(true);
    gltf.scene.traverse((obj) => {
      if ((obj as THREE.Mesh).isMesh) {
        const mesh = obj as THREE.Mesh;
        const g = mesh.geometry.clone();
        g.applyMatrix4(mesh.matrixWorld);
        geometries.push(normalizeGeometry(g));
        if (!loadedMaterial && mesh.material instanceof THREE.MeshStandardMaterial) {
          loadedMaterial = mesh.material.clone();
          loadedMaterial.side = THREE.DoubleSide;
        }
      }
    });
  } else if (ext === 'obj') {
    const loader = new OBJLoader();
    const group = await loader.loadAsync(url);
    group.updateMatrixWorld(true);
    group.traverse((obj) => {
      if ((obj as THREE.Mesh).isMesh) {
        const mesh = obj as THREE.Mesh;
        const g = mesh.geometry.clone();
        g.applyMatrix4(mesh.matrixWorld);
        geometries.push(normalizeGeometry(g));
      }
    });
  } else if (ext === 'stl') {
    const loader = new STLLoader();
    const geo = await loader.loadAsync(url);
    geometries.push(normalizeGeometry(geo));
  } else if (ext === 'ply') {
    const loader = new PLYLoader();
    const geo = await loader.loadAsync(url);
    geometries.push(normalizeGeometry(geo));
  }

  if (geometries.length === 0) {
    return buildPresetAsset('sculpt_bust');
  }

  const merged = mergeGeometries(geometries, false);
  merged.computeBoundingBox();
  if (merged.boundingBox) {
    const size = new THREE.Vector3();
    merged.boundingBox.getSize(size);
    const maxDim = Math.max(size.x, size.y, size.z) || 1;
    const scale = 2.4 / maxDim;
    merged.scale(scale, scale, scale);
    merged.center();
  }
  merged.computeVertexNormals();

  const material =
    loadedMaterial ||
    new THREE.MeshStandardMaterial({
      color: new THREE.Color('#c8ccd4'),
      roughness: 0.48,
      metalness: 0.08,
      side: THREE.DoubleSide,
    });

  return {
    geometry: merged,
    material,
    splatCloud: buildSplatCloudFromGeometry(merged, '#99f6e4'),
  };
}

/**
 * Filter triangles in a non-indexed BufferGeometry using a predicate on triangle centroids.
 */
export function filterGeometryTriangles(
  geometry: THREE.BufferGeometry,
  keepTriangle: (cx: number, cy: number, cz: number) => boolean
): THREE.BufferGeometry {
  const src = geometry.index ? geometry.toNonIndexed() : geometry;
  const pos = src.getAttribute('position');
  const norm = src.getAttribute('normal');
  const uv = src.getAttribute('uv');

  const keptPos: number[] = [];
  const keptNorm: number[] = [];
  const keptUv: number[] = [];

  for (let i = 0; i < pos.count; i += 3) {
    const cx = (pos.getX(i) + pos.getX(i + 1) + pos.getX(i + 2)) / 3;
    const cy = (pos.getY(i) + pos.getY(i + 1) + pos.getY(i + 2)) / 3;
    const cz = (pos.getZ(i) + pos.getZ(i + 1) + pos.getZ(i + 2)) / 3;

    if (keepTriangle(cx, cy, cz)) {
      for (let k = 0; k < 3; k++) {
        const idx = i + k;
        keptPos.push(pos.getX(idx), pos.getY(idx), pos.getZ(idx));
        if (norm) keptNorm.push(norm.getX(idx), norm.getY(idx), norm.getZ(idx));
        if (uv) keptUv.push(uv.getX(idx), uv.getY(idx));
      }
    }
  }

  const out = new THREE.BufferGeometry();
  out.setAttribute('position', new THREE.Float32BufferAttribute(keptPos, 3));
  if (keptNorm.length) out.setAttribute('normal', new THREE.Float32BufferAttribute(keptNorm, 3));
  else out.computeVertexNormals();
  if (keptUv.length) out.setAttribute('uv', new THREE.Float32BufferAttribute(keptUv, 2));
  return out;
}

/**
 * Fast vertex-clustering mesh decimation for interactive triangle reduction.
 */
export function decimateGeometry(
  geometry: THREE.BufferGeometry,
  keepRatio: number
): THREE.BufferGeometry {
  if (keepRatio >= 0.98) return geometry.clone();
  const src = geometry.index ? geometry.toNonIndexed() : geometry;
  const pos = src.getAttribute('position');
  const uv = src.getAttribute('uv');
  src.computeBoundingBox();
  const box = src.boundingBox || new THREE.Box3(new THREE.Vector3(-1, -1, -1), new THREE.Vector3(1, 1, 1));
  const size = new THREE.Vector3();
  box.getSize(size);
  const maxDim = Math.max(size.x, size.y, size.z) || 1;
  const gridRes = Math.max(6, Math.round(10 + keepRatio * 55));
  const cell = maxDim / gridRes;

  const snap = (v: number) => Math.round(v / cell) * cell;
  const keptPos: number[] = [];
  const keptUv: number[] = [];

  for (let i = 0; i < pos.count; i += 3) {
    const ax = snap(pos.getX(i));
    const ay = snap(pos.getY(i));
    const az = snap(pos.getZ(i));
    const bx = snap(pos.getX(i + 1));
    const by = snap(pos.getY(i + 1));
    const bz = snap(pos.getZ(i + 1));
    const cx = snap(pos.getX(i + 2));
    const cy = snap(pos.getY(i + 2));
    const cz = snap(pos.getZ(i + 2));

    const sameAB = ax === bx && ay === by && az === bz;
    const sameBC = bx === cx && by === cy && bz === cz;
    const sameCA = cx === ax && cy === ay && cz === az;
    if (sameAB || sameBC || sameCA) continue;

    keptPos.push(ax, ay, az, bx, by, bz, cx, cy, cz);
    if (uv) {
      keptUv.push(
        uv.getX(i),
        uv.getY(i),
        uv.getX(i + 1),
        uv.getY(i + 1),
        uv.getX(i + 2),
        uv.getY(i + 2)
      );
    }
  }

  if (keptPos.length < 9) return geometry.clone();
  const out = new THREE.BufferGeometry();
  out.setAttribute('position', new THREE.Float32BufferAttribute(keptPos, 3));
  if (keptUv.length) out.setAttribute('uv', new THREE.Float32BufferAttribute(keptUv, 2));
  out.computeVertexNormals();
  return out;
}

export function geometryToPLYString(geometry: THREE.BufferGeometry): string {
  const src = geometry.index ? geometry.toNonIndexed() : geometry;
  const pos = src.getAttribute('position');
  const norm = src.getAttribute('normal');
  const vertCount = pos.count;
  const faceCount = Math.floor(vertCount / 3);

  const lines: string[] = [
    'ply',
    'format ascii 1.0',
    `element vertex ${vertCount}`,
    'property float x',
    'property float y',
    'property float z',
    'property float nx',
    'property float ny',
    'property float nz',
    `element face ${faceCount}`,
    'property list uchar int vertex_indices',
    'end_header',
  ];

  for (let i = 0; i < vertCount; i++) {
    const nx = norm ? norm.getX(i) : 0;
    const ny = norm ? norm.getY(i) : 1;
    const nz = norm ? norm.getZ(i) : 0;
    lines.push(
      `${pos.getX(i).toFixed(5)} ${pos.getY(i).toFixed(5)} ${pos.getZ(i).toFixed(5)} ${nx.toFixed(4)} ${ny.toFixed(4)} ${nz.toFixed(4)}`
    );
  }
  for (let f = 0; f < faceCount; f++) {
    const a = f * 3;
    lines.push(`3 ${a} ${a + 1} ${a + 2}`);
  }
  return lines.join('\n');
}
