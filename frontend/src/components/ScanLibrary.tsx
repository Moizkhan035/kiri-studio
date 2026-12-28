import React from 'react';
import {
  Box,
  Cpu,
  FolderOpen,
  Layers,
  Play,
  Scan,
  Search,
  Sparkles,
  Trash2,
  Upload,
} from 'lucide-react';
import type { ScanItem, ScanMode } from '../types';

interface ScanLibraryProps {
  scans: ScanItem[];
  filterMode: string;
  searchQuery: string;
  onFilterModeChange: (mode: string) => void;
  onSearchChange: (q: string) => void;
  onOpenStudio: (scan: ScanItem) => void;
  onOpenCapture: (defaultMode?: ScanMode) => void;
  onImportDirectModel: (file: File) => void;
  onDeleteScan: (scanId: string) => void;
}

export const MODE_LABELS: Record<ScanMode, string> = {
  photo_scan: 'Photo Scan',
  '3dgs': '3DGS + Mesh',
  featureless: 'Featureless NSR',
  lidar: 'LiDAR / Depth',
};

function getThumbSrc(scan: ScanItem): string {
  if (scan.thumbnail_url) return scan.thumbnail_url;
  if (scan.preset_model) return `/thumbnails/${scan.preset_model}.jpg`;
  if (scan.mode === '3dgs') return '/thumbnails/splat_artifact.jpg';
  if (scan.mode === 'featureless') return '/thumbnails/ceramic_vessel.jpg';
  if (scan.mode === 'lidar') return '/thumbnails/lidar_room.jpg';
  return '/thumbnails/sculpt_bust.jpg';
}

export const ScanLibrary: React.FC<ScanLibraryProps> = ({
  scans,
  filterMode,
  searchQuery,
  onFilterModeChange,
  onSearchChange,
  onOpenStudio,
  onOpenCapture,
  onImportDirectModel,
  onDeleteScan,
}) => {
  const fileInputRef = React.useRef<HTMLInputElement | null>(null);

  const handleFilePick = (e: React.ChangeEvent<HTMLInputElement>) => {
    const file = e.target.files?.[0];
    if (file) {
      onImportDirectModel(file);
      e.target.value = '';
    }
  };

  return (
    <div className="workspace-scroll">
      <div className="library-toolbar">
        <div className="filter-tabs" role="tablist" aria-label="Filter scans by mode">
          {[
            { id: 'all', label: 'All Scans' },
            { id: 'photo_scan', label: 'Photo Scan' },
            { id: '3dgs', label: '3DGS + Mesh' },
            { id: 'featureless', label: 'Featureless NSR' },
            { id: 'lidar', label: 'LiDAR / Depth' },
          ].map((tab) => (
            <button
              key={tab.id}
              id={`filter-tab-${tab.id}`}
              type="button"
              role="tab"
              aria-selected={filterMode === tab.id}
              className={`filter-tab ${filterMode === tab.id ? 'active' : ''}`}
              onClick={() => onFilterModeChange(tab.id)}
            >
              {tab.label}
            </button>
          ))}
        </div>

        <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
          <div className="search-box">
            <Search size={15} color="#687385" />
            <input
              id="library-search-input"
              type="text"
              placeholder="Search scans..."
              value={searchQuery}
              onChange={(e) => onSearchChange(e.target.value)}
            />
          </div>

          <input
            ref={fileInputRef}
            type="file"
            accept=".glb,.gltf,.obj,.stl,.ply"
            style={{ display: 'none' }}
            onChange={handleFilePick}
          />
          <button
            id="import-model-btn"
            type="button"
            className="btn"
            onClick={() => fileInputRef.current?.click()}
            title="Import an existing GLB, OBJ, STL, or PLY file directly into 3D Studio"
          >
            <Upload size={15} />
            Import 3D File
          </button>
        </div>
      </div>

      {scans.length === 0 ? (
        <div className="panel-card" style={{ textAlign: 'center', padding: '56px 24px' }}>
          <FolderOpen size={36} color="#687385" style={{ marginBottom: 12 }} />
          <h2>No scans match this filter</h2>
          <p className="panel-subtitle">
            Start a new photogrammetry or 3D Gaussian Splatting scan, or import an existing 3D mesh.
          </p>
          <button type="button" className="btn btn-primary" onClick={() => onOpenCapture('photo_scan')}>
            <Scan size={15} />
            Create First Scan
          </button>
        </div>
      ) : (
        <div className="scan-grid">
          {scans.map((scan) => {
            const isProcessing = scan.status === 'processing' || scan.status === 'queued';
            const tris = scan.stats?.triangles;
            return (
              <article key={scan.id} className="scan-card" id={`scan-card-${scan.id}`}>
                <div
                  className="scan-thumb-wrap"
                  onClick={() => !isProcessing && onOpenStudio(scan)}
                >
                  <img className="scan-thumb" src={getThumbSrc(scan)} alt={scan.title} />
                  <div className="scan-thumb-overlay">
                    <div className="scan-thumb-top">
                      <span className={`mode-tag mode-${scan.mode}`}>
                        {scan.mode === '3dgs' ? (
                          <Sparkles size={11} />
                        ) : scan.mode === 'lidar' ? (
                          <Layers size={11} />
                        ) : (
                          <Box size={11} />
                        )}
                        {MODE_LABELS[scan.mode]}
                      </span>
                      {isProcessing && (
                        <span
                          className="mode-tag"
                          style={{ background: 'rgba(245, 158, 11, 0.22)', color: '#fcd34d' }}
                        >
                          <Cpu size={11} />
                          {scan.progress}%
                        </span>
                      )}
                    </div>
                    <div className="scan-thumb-bottom">
                      <span>{scan.input_count} {scan.input_type}</span>
                      <span>
                        {tris ? `${(tris / 1000).toFixed(1)}k tris` : scan.stats?.topology || scan.stage}
                      </span>
                    </div>
                  </div>
                </div>

                <div className="scan-card-body">
                  <div>
                    <h3
                      className="scan-card-title"
                      onClick={() => !isProcessing && onOpenStudio(scan)}
                    >
                      {scan.title}
                    </h3>
                    <p className="scan-card-desc">
                      {scan.description || '3D capture project ready for reconstruction and studio editing.'}
                    </p>
                  </div>

                  {isProcessing ? (
                    <div>
                      <div
                        style={{
                          display: 'flex',
                          justifyContent: 'space-between',
                          fontSize: 11.5,
                          marginBottom: 6,
                          color: '#fcd34d',
                          fontFamily: 'var(--font-mono)',
                        }}
                      >
                        <span>{scan.stage.replaceAll('_', ' ')}</span>
                        <span>{scan.progress}%</span>
                      </div>
                      <div className="progress-bar-track">
                        <div className="progress-bar-fill" style={{ width: `${scan.progress}%` }} />
                      </div>
                    </div>
                  ) : (
                    <div className="scan-card-meta">
                      <span>{scan.settings.texture_resolution.toUpperCase()} Tex</span>
                      {scan.settings.quad_retopology && <span>• Quad Mesh</span>}
                      {scan.settings.generate_pbr && <span>• PBR</span>}
                      {scan.stats?.file_size_mb ? <span>• {scan.stats.file_size_mb} MB</span> : null}
                    </div>
                  )}

                  <div className="scan-card-actions">
                    <button
                      type="button"
                      className="btn btn-primary btn-sm"
                      style={{ flex: 1 }}
                      disabled={isProcessing}
                      onClick={() => onOpenStudio(scan)}
                    >
                      <Play size={13} />
                      Open 3D Studio
                    </button>
                    <button
                      type="button"
                      className="btn btn-ghost btn-icon"
                      aria-label={`Delete ${scan.title}`}
                      onClick={() => onDeleteScan(scan.id)}
                      title="Delete scan"
                    >
                      <Trash2 size={15} />
                    </button>
                  </div>
                </div>
              </article>
            );
          })}
        </div>
      )}
    </div>
  );
};
