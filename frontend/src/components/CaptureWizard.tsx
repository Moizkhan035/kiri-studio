import React, { useEffect, useRef, useState } from 'react';
import {
  Camera,
  Check,
  Film,
  Layers,
  Scan,
  Sparkles,
  UploadCloud,
  Video,
  X,
} from 'lucide-react';
import type { ScanMode, ScanSettings } from '../types';

interface CaptureWizardProps {
  initialMode?: ScanMode;
  submitting: boolean;
  onSubmitScan: (payload: {
    title: string;
    description: string;
    mode: ScanMode;
    files: File[];
    settings: ScanSettings;
  }) => Promise<void>;
}

const DEFAULT_SETTINGS: ScanSettings = {
  mesh_quality: 'high',
  texture_resolution: '4k',
  ai_masking: true,
  quad_retopology: true,
  target_polycount: 50000,
  generate_pbr: true,
  generate_mesh_from_3dgs: true,
  auto_rigging: false,
  export_formats: ['glb', 'obj', 'stl'],
};

const MODES: { id: ScanMode; label: string; desc: string; icon: React.ReactNode }[] = [
  {
    id: 'photo_scan',
    label: 'Photo Scan',
    desc: 'COLMAP + OpenMVS photogrammetry from 20–300 overlapping photos.',
    icon: <Camera size={16} color="#5eead4" />,
  },
  {
    id: '3dgs',
    label: '3D Gaussian Splatting',
    desc: 'gsplat radiance field from video or photos with optional 3DGS-to-Mesh.',
    icon: <Sparkles size={16} color="#7dd3fc" />,
  },
  {
    id: 'featureless',
    label: 'Featureless Object (NSR)',
    desc: 'Neural surface reconstruction for glossy, reflective, or transparent items.',
    icon: <Scan size={16} color="#fcd34d" />,
  },
  {
    id: 'lidar',
    label: 'LiDAR / Depth Import',
    desc: 'Metric spatial rooms, floor plans, or depth-fused .PLY/.GLB datasets.',
    icon: <Layers size={16} color="#6ee7b7" />,
  },
];

const ALL_FORMATS = ['glb', 'obj', 'stl', 'ply', 'fbx', 'usdz'];

export const CaptureWizard: React.FC<CaptureWizardProps> = ({
  initialMode = 'photo_scan',
  submitting,
  onSubmitScan,
}) => {
  const [mode, setMode] = useState<ScanMode>(initialMode);
  const [sourceTab, setSourceTab] = useState<'upload' | 'camera'>('upload');
  const [title, setTitle] = useState('');
  const [description, setDescription] = useState('');
  const [files, setFiles] = useState<File[]>([]);
  const [previews, setPreviews] = useState<string[]>([]);
  const [dragging, setDragging] = useState(false);
  const [settings, setSettings] = useState<ScanSettings>(DEFAULT_SETTINGS);

  // WebRTC browser camera capture state
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const [cameraActive, setCameraActive] = useState(false);
  const [cameraError, setCameraError] = useState<string | null>(null);
  const [exposureBias, setExposureBias] = useState(0);

  const fileInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    return () => {
      if (streamRef.current) {
        streamRef.current.getTracks().forEach((t) => t.stop());
      }
      previews.forEach((url) => URL.revokeObjectURL(url));
    };
  }, []);

  const addFiles = (incoming: FileList | File[]) => {
    const arr = Array.from(incoming);
    if (!arr.length) return;
    setFiles((prev) => [...prev, ...arr]);
    const newUrls = arr.map((f) => (f.type.startsWith('image/') ? URL.createObjectURL(f) : ''));
    setPreviews((prev) => [...prev, ...newUrls]);
    if (!title) {
      const base = arr[0].name.replace(/\.[^.]+$/, '').replace(/[_-]+/g, ' ');
      setTitle(base.slice(0, 40) || 'New 3D Scan');
    }
  };

  const removeFileAt = (index: number) => {
    setFiles((prev) => prev.filter((_, i) => i !== index));
    setPreviews((prev) => {
      if (prev[index]) URL.revokeObjectURL(prev[index]);
      return prev.filter((_, i) => i !== index);
    });
  };

  const startCamera = async () => {
    setCameraError(null);
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: 'environment', width: { ideal: 1920 }, height: { ideal: 1080 } },
        audio: false,
      });
      streamRef.current = stream;
      if (videoRef.current) {
        videoRef.current.srcObject = stream;
      }
      setCameraActive(true);
    } catch {
      setCameraError('Camera unavailable in this browser/device. Switch to Upload Photos / Video instead.');
    }
  };

  const stopCamera = () => {
    if (streamRef.current) {
      streamRef.current.getTracks().forEach((t) => t.stop());
      streamRef.current = null;
    }
    setCameraActive(false);
  };

  const capturePhoto = () => {
    const video = videoRef.current;
    if (!video || !cameraActive) return;
    const canvas = document.createElement('canvas');
    canvas.width = video.videoWidth || 1280;
    canvas.height = video.videoHeight || 720;
    const ctx = canvas.getContext('2d');
    if (!ctx) return;
    ctx.filter = `brightness(${100 + exposureBias * 12}%)`;
    ctx.drawImage(video, 0, 0, canvas.width, canvas.height);
    canvas.toBlob(
      (blob) => {
        if (!blob) return;
        const shotFile = new File([blob], `capture_${String(files.length + 1).padStart(3, '0')}.jpg`, {
          type: 'image/jpeg',
        });
        addFiles([shotFile]);
      },
      'image/jpeg',
      0.92
    );
  };

  const toggleFormat = (fmt: string) => {
    setSettings((s) => {
      const exists = s.export_formats.includes(fmt);
      const next = exists ? s.export_formats.filter((x) => x !== fmt) : [...s.export_formats, fmt];
      return { ...s, export_formats: next.length ? next : ['glb'] };
    });
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    stopCamera();
    await onSubmitScan({
      title: title.trim() || `${MODES.find((m) => m.id === mode)?.label} ${new Date().toLocaleTimeString()}`,
      description: description.trim(),
      mode,
      files,
      settings,
    });
  };

  return (
    <div className="workspace-scroll">
      <form onSubmit={handleSubmit} className="wizard-layout">
        {/* Left column: Scan Mode + Capture / Upload */}
        <div style={{ display: 'flex', flexDirection: 'column', gap: 18 }}>
          <section className="panel-card">
            <h2>1. Select Scanning Method</h2>
            <p className="panel-subtitle">
              Choose the reconstruction engine matching your object surface and capture media.
            </p>
            <div className="mode-selector-grid">
              {MODES.map((m) => (
                <button
                  key={m.id}
                  id={`select-mode-${m.id}`}
                  type="button"
                  className={`mode-option ${mode === m.id ? 'selected' : ''}`}
                  onClick={() => setMode(m.id)}
                >
                  <div className="mode-option-head">
                    {m.icon}
                    <span>{m.label}</span>
                  </div>
                  <div className="mode-option-desc">{m.desc}</div>
                </button>
              ))}
            </div>

            <div className="field-group">
              <label className="field-label" htmlFor="scan-title-input">
                Project Name
              </label>
              <input
                id="scan-title-input"
                className="text-input"
                type="text"
                placeholder="e.g., Vintage Camera Turntable Scan"
                value={title}
                onChange={(e) => setTitle(e.target.value)}
              />
            </div>

            <div className="field-group" style={{ marginBottom: 0 }}>
              <label className="field-label" htmlFor="scan-desc-input">
                Notes (optional)
              </label>
              <input
                id="scan-desc-input"
                className="text-input"
                type="text"
                placeholder="Lighting notes, lens focal length, turntable steps..."
                value={description}
                onChange={(e) => setDescription(e.target.value)}
              />
            </div>
          </section>

          <section className="panel-card">
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: 12 }}>
              <div>
                <h2>2. Capture or Upload Media</h2>
                <p className="panel-subtitle" style={{ marginBottom: 0 }}>
                  Upload overlapping JPG/PNG photos, an orbit MP4/MOV video, or drop a 3D file directly.
                </p>
              </div>
              <div className="capture-switch" style={{ marginBottom: 0 }}>
                <button
                  type="button"
                  className={sourceTab === 'upload' ? 'active' : ''}
                  onClick={() => {
                    stopCamera();
                    setSourceTab('upload');
                  }}
                >
                  <UploadCloud size={14} /> Upload
                </button>
                <button
                  type="button"
                  className={sourceTab === 'camera' ? 'active' : ''}
                  onClick={() => setSourceTab('camera')}
                >
                  <Camera size={14} /> Live Camera
                </button>
              </div>
            </div>

            {sourceTab === 'upload' ? (
              <>
                <input
                  ref={fileInputRef}
                  type="file"
                  multiple
                  accept="image/*,video/*,.glb,.gltf,.obj,.stl,.ply"
                  style={{ display: 'none' }}
                  onChange={(e) => e.target.files && addFiles(e.target.files)}
                />
                <div
                  id="upload-dropzone"
                  className={`dropzone ${dragging ? 'dragging' : ''}`}
                  onClick={() => fileInputRef.current?.click()}
                  onDragOver={(e) => {
                    e.preventDefault();
                    setDragging(true);
                  }}
                  onDragLeave={() => setDragging(false)}
                  onDrop={(e) => {
                    e.preventDefault();
                    setDragging(false);
                    if (e.dataTransfer.files) addFiles(e.dataTransfer.files);
                  }}
                >
                  <UploadCloud size={30} color="#14b8a6" style={{ marginBottom: 10 }} />
                  <div style={{ fontWeight: 700, marginBottom: 4 }}>
                    Drop photos, orbit video, or 3D meshes here
                  </div>
                  <div style={{ fontSize: 12, color: 'var(--text-secondary)' }}>
                    Supports JPG, PNG, WEBP, MP4, MOV, GLB, OBJ, STL, PLY — up to 300 photos per scan
                  </div>
                </div>
              </>
            ) : (
              <div>
                <div className="camera-stage">
                  <video ref={videoRef} autoPlay playsInline muted />
                  <div className="camera-reticle">
                    <div className="camera-ring" />
                  </div>
                  {!cameraActive && (
                    <div
                      style={{
                        position: 'absolute',
                        inset: 0,
                        display: 'flex',
                        flexDirection: 'column',
                        alignItems: 'center',
                        justifyContent: 'center',
                        gap: 10,
                        padding: 20,
                        textAlign: 'center',
                        background: 'rgba(10,12,16,0.75)',
                      }}
                    >
                      <Video size={28} color="#14b8a6" />
                      <div style={{ fontWeight: 600 }}>Guided 360° Orbit Camera</div>
                      {cameraError && (
                        <div style={{ fontSize: 12, color: '#fda4af', maxWidth: 360 }}>{cameraError}</div>
                      )}
                      <button type="button" className="btn btn-primary" onClick={startCamera}>
                        Enable Camera
                      </button>
                    </div>
                  )}

                  {cameraActive && (
                    <div className="camera-controls-bar">
                      <div style={{ display: 'flex', alignItems: 'center', gap: 10, fontSize: 12 }}>
                        <span style={{ fontFamily: 'var(--font-mono)' }}>EV {exposureBias > 0 ? `+${exposureBias}` : exposureBias}</span>
                        <input
                          type="range"
                          min={-3}
                          max={3}
                          step={1}
                          value={exposureBias}
                          onChange={(e) => setExposureBias(Number(e.target.value))}
                          style={{ width: 90 }}
                        />
                      </div>
                      <button type="button" className="btn btn-primary btn-sm" onClick={capturePhoto}>
                        <Camera size={14} /> Snap ({files.length})
                      </button>
                      <button type="button" className="btn btn-sm" onClick={stopCamera}>
                        Stop
                      </button>
                    </div>
                  )}
                </div>
              </div>
            )}

            {files.length > 0 && (
              <div>
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    marginTop: 14,
                    fontSize: 12,
                    color: 'var(--text-secondary)',
                  }}
                >
                  <span>{files.length} file(s) staged for upload</span>
                  <button
                    type="button"
                    className="btn btn-ghost btn-sm"
                    onClick={() => {
                      setFiles([]);
                      setPreviews([]);
                    }}
                  >
                    Clear all
                  </button>
                </div>
                <div className="filmstrip">
                  {files.map((file, idx) => (
                    <div key={`${file.name}-${idx}`} className="filmstrip-item" title={file.name}>
                      {previews[idx] ? (
                        <img src={previews[idx]} alt={file.name} />
                      ) : (
                        <div
                          style={{
                            width: '100%',
                            height: '100%',
                            display: 'grid',
                            placeItems: 'center',
                            color: '#7dd3fc',
                            fontSize: 10,
                            fontFamily: 'var(--font-mono)',
                          }}
                        >
                          <Film size={16} />
                        </div>
                      )}
                      <button
                        type="button"
                        className="filmstrip-remove"
                        onClick={() => removeFileAt(idx)}
                      >
                        <X size={10} />
                      </button>
                    </div>
                  ))}
                </div>
              </div>
            )}
          </section>
        </div>

        {/* Right column: KIRI-style Reconstruction Parameters */}
        <aside className="panel-card" style={{ height: 'fit-content' }}>
          <h2>3. Reconstruction Settings</h2>
          <p className="panel-subtitle">
            Configure mesh density, PBR baking, retopology, and output formats.
          </p>

          <div className="field-group">
            <span className="field-label">Mesh Quality</span>
            <div className="segmented">
              {(['low', 'medium', 'high', 'ultra'] as const).map((q) => (
                <button
                  key={q}
                  type="button"
                  className={settings.mesh_quality === q ? 'active' : ''}
                  onClick={() => setSettings((s) => ({ ...s, mesh_quality: q }))}
                >
                  {q.charAt(0).toUpperCase() + q.slice(1)}
                </button>
              ))}
            </div>
          </div>

          <div className="field-group">
            <span className="field-label">Texture Resolution</span>
            <div className="segmented">
              {(['1k', '2k', '4k', '8k'] as const).map((res) => (
                <button
                  key={res}
                  type="button"
                  className={settings.texture_resolution === res ? 'active' : ''}
                  onClick={() => setSettings((s) => ({ ...s, texture_resolution: res }))}
                >
                  {res.toUpperCase()}
                </button>
              ))}
            </div>
          </div>

          <div style={{ margin: '14px 0' }}>
            <div className="toggle-row">
              <div>
                <div className="toggle-title">AI Object Masking</div>
                <div className="toggle-hint">Auto-isolate subject from background (rembg / SAM)</div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={settings.ai_masking}
                className={`switch ${settings.ai_masking ? 'on' : ''}`}
                onClick={() => setSettings((s) => ({ ...s, ai_masking: !s.ai_masking }))}
              >
                <span className="switch-thumb" />
              </button>
            </div>

            <div className="toggle-row">
              <div>
                <div className="toggle-title">Quad-Mesh Retopology</div>
                <div className="toggle-hint">Clean animation-ready quad topology & UV unwrap</div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={settings.quad_retopology}
                className={`switch ${settings.quad_retopology ? 'on' : ''}`}
                onClick={() => setSettings((s) => ({ ...s, quad_retopology: !s.quad_retopology }))}
              >
                <span className="switch-thumb" />
              </button>
            </div>

            {settings.quad_retopology && (
              <div className="range-row" style={{ paddingTop: 8 }}>
                <div className="range-head">
                  <span>Target Polycount</span>
                  <span>{(settings.target_polycount / 1000).toFixed(0)}k faces</span>
                </div>
                <input
                  type="range"
                  min={5000}
                  max={250000}
                  step={5000}
                  value={settings.target_polycount}
                  onChange={(e) =>
                    setSettings((s) => ({ ...s, target_polycount: Number(e.target.value) }))
                  }
                />
              </div>
            )}

            <div className="toggle-row">
              <div>
                <div className="toggle-title">AI PBR Material Maps</div>
                <div className="toggle-hint">Generate Albedo, Normal, Roughness & AO textures</div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={settings.generate_pbr}
                className={`switch ${settings.generate_pbr ? 'on' : ''}`}
                onClick={() => setSettings((s) => ({ ...s, generate_pbr: !s.generate_pbr }))}
              >
                <span className="switch-thumb" />
              </button>
            </div>

            {mode === '3dgs' && (
              <div className="toggle-row">
                <div>
                  <div className="toggle-title">3DGS-to-Mesh Extraction</div>
                  <div className="toggle-hint">Output companion polygon mesh alongside .PLY splat</div>
                </div>
                <button
                  type="button"
                  role="switch"
                  aria-checked={settings.generate_mesh_from_3dgs}
                  className={`switch ${settings.generate_mesh_from_3dgs ? 'on' : ''}`}
                  onClick={() =>
                    setSettings((s) => ({
                      ...s,
                      generate_mesh_from_3dgs: !s.generate_mesh_from_3dgs,
                    }))
                  }
                >
                  <span className="switch-thumb" />
                </button>
              </div>
            )}

            <div className="toggle-row">
              <div>
                <div className="toggle-title">Auto-Rig Skeleton</div>
                <div className="toggle-hint">Generate humanoid armature for character scans</div>
              </div>
              <button
                type="button"
                role="switch"
                aria-checked={settings.auto_rigging}
                className={`switch ${settings.auto_rigging ? 'on' : ''}`}
                onClick={() => setSettings((s) => ({ ...s, auto_rigging: !s.auto_rigging }))}
              >
                <span className="switch-thumb" />
              </button>
            </div>
          </div>

          <div className="field-group">
            <span className="field-label">Export Formats</span>
            <div className="format-chips">
              {ALL_FORMATS.map((fmt) => (
                <button
                  key={fmt}
                  type="button"
                  className={`format-chip ${settings.export_formats.includes(fmt) ? 'selected' : ''}`}
                  onClick={() => toggleFormat(fmt)}
                >
                  {settings.export_formats.includes(fmt) && <Check size={10} style={{ marginRight: 3 }} />}
                  .{fmt.toUpperCase()}
                </button>
              ))}
            </div>
          </div>

          <button
            id="start-reconstruction-btn"
            type="submit"
            className="btn btn-primary"
            style={{ width: '100%', padding: '11px 16px', marginTop: 8 }}
            disabled={submitting}
          >
            <Scan size={16} />
            {submitting
              ? 'Creating Scan Job...'
              : files.length > 0
                ? `Start Reconstruction (${files.length} files)`
                : 'Start Demo Reconstruction'}
          </button>
        </aside>
      </form>
    </div>
  );
};
