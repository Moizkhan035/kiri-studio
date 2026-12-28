import { useCallback, useEffect, useState } from 'react';
import {
  Activity,
  Box,
  Cpu,
  FolderKanban,
  Moon,
  Plus,
  ScanLine,
  Sun,
} from 'lucide-react';
import { api } from './api';
import { CaptureWizard } from './components/CaptureWizard';
import { QueueView } from './components/QueueView';
import { ScanLibrary } from './components/ScanLibrary';
import { Studio3D } from './components/Studio3D';
import type {
  EditorState,
  HealthResponse,
  ScanItem,
  ScanMode,
  ScanSettings,
} from './types';

type ActiveTab = 'library' | 'capture' | 'studio' | 'queue';

export function App() {
  const [tab, setTab] = useState<ActiveTab>('library');
  const [theme, setTheme] = useState<'dark' | 'light'>('dark');
  const [scans, setScans] = useState<ScanItem[]>([]);
  const [health, setHealth] = useState<HealthResponse | null>(null);
  const [filterMode, setFilterMode] = useState<string>('all');
  const [searchQuery, setSearchQuery] = useState<string>('');
  const [activeScan, setActiveScan] = useState<ScanItem | null>(null);
  const [captureDefaultMode, setCaptureDefaultMode] = useState<ScanMode>('photo_scan');
  const [submitting, setSubmitting] = useState(false);
  const [toast, setToast] = useState<string | null>(null);

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
  }, [theme]);

  const showToast = useCallback((msg: string) => {
    setToast(msg);
    setTimeout(() => {
      setToast((prev) => (prev === msg ? null : prev));
    }, 3200);
  }, []);

  const loadData = useCallback(async () => {
    try {
      const [scansRes, healthRes] = await Promise.all([
        api.listScans({ mode: filterMode, q: searchQuery }),
        api.health(),
      ]);
      setScans(scansRes.scans);
      setHealth(healthRes);
    } catch {
      // backend may still be starting
    }
  }, [filterMode, searchQuery]);

  useEffect(() => {
    loadData();
    const timer = setInterval(loadData, 2500);
    return () => clearInterval(timer);
  }, [loadData]);

  const activeJobsCount = scans.filter(
    (s) => s.status === 'processing' || s.status === 'queued'
  ).length;

  const handleOpenStudio = (scan: ScanItem) => {
    setActiveScan(scan);
    setTab('studio');
  };

  const handleOpenCapture = (mode: ScanMode = 'photo_scan') => {
    setCaptureDefaultMode(mode);
    setTab('capture');
  };

  const handleSubmitScan = async (payload: {
    title: string;
    description: string;
    mode: ScanMode;
    files: File[];
    settings: ScanSettings;
  }) => {
    setSubmitting(true);
    try {
      const hasDirectModel = payload.files.some((f) =>
        /\.(glb|gltf|obj|stl|ply)$/i.test(f.name)
      );
      const hasVideo = payload.files.some((f) => /\.(mp4|mov|webm|mkv)$/i.test(f.name));
      const inputType = hasDirectModel ? 'model' : hasVideo ? 'video' : 'photos';

      const created = await api.createScan({
        title: payload.title,
        description: payload.description,
        mode: payload.mode,
        input_type: inputType,
        settings: payload.settings,
      });

      const scanId = created.scan.id;
      if (payload.files.length > 0) {
        const uploaded = await api.uploadFiles(scanId, payload.files);
        if (hasDirectModel) {
          await loadData();
          setActiveScan(uploaded.scan);
          setTab('studio');
          showToast(`Imported ${payload.files[0].name} into 3D Studio`);
          return;
        }
      }

      await api.startScan(scanId);
      await loadData();
      setTab('queue');
      showToast(`Started ${payload.mode} reconstruction job`);
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Failed to start scan');
    } finally {
      setSubmitting(false);
    }
  };

  const handleImportDirectModel = async (file: File) => {
    try {
      const title = file.name.replace(/\.[^.]+$/, '');
      const created = await api.createScan({
        title,
        description: `Imported local 3D mesh (${file.name})`,
        mode: 'photo_scan',
        input_type: 'model',
        settings: {
          mesh_quality: 'high',
          texture_resolution: '4k',
          ai_masking: false,
          quad_retopology: false,
          target_polycount: 50000,
          generate_pbr: true,
          generate_mesh_from_3dgs: false,
          auto_rigging: false,
          export_formats: ['glb', 'obj', 'stl', 'ply'],
        },
      });
      const uploaded = await api.uploadFiles(created.scan.id, [file]);
      await loadData();
      setActiveScan(uploaded.scan);
      setTab('studio');
      showToast(`Loaded ${file.name} in 3D Studio`);
    } catch (err) {
      showToast(err instanceof Error ? err.message : 'Import failed');
    }
  };

  const handleDeleteScan = async (scanId: string) => {
    try {
      await api.deleteScan(scanId);
      if (activeScan?.id === scanId) {
        setActiveScan(null);
        setTab('library');
      }
      await loadData();
      showToast('Scan deleted');
    } catch {
      showToast('Could not delete scan');
    }
  };

  const handleSaveEditorState = async (scanId: string, editorState: EditorState) => {
    const res = await api.updateScan(scanId, { editor_state: editorState });
    setActiveScan(res.scan);
    await loadData();
  };

  const headerTitle =
    tab === 'library'
      ? 'Scan Library'
      : tab === 'capture'
        ? 'New 3D Scan'
        : tab === 'queue'
          ? 'Pipeline & GPU Workers'
          : activeScan
            ? `3D Studio — ${activeScan.title}`
            : '3D Studio';

  return (
    <div className="app-shell">
      <aside className="app-sidebar">
        <div className="brand-lockup">
          <div className="brand-mark">
            <ScanLine size={19} strokeWidth={2.4} />
          </div>
          <div className="brand-text">
            <div className="brand-title">KIRI Studio</div>
            <div className="brand-sub">OPEN 3D SCANNER</div>
          </div>
        </div>

        <button
          id="sidebar-new-scan-btn"
          type="button"
          className="sidebar-cta"
          onClick={() => handleOpenCapture('photo_scan')}
        >
          <Plus size={16} strokeWidth={2.5} />
          <span>New 3D Scan</span>
        </button>

        <div>
          <div className="nav-section-label">Workspace</div>
          <nav className="nav-list" aria-label="Main navigation">
            <button
              id="nav-library"
              type="button"
              className={`nav-item ${tab === 'library' ? 'active' : ''}`}
              onClick={() => setTab('library')}
            >
              <FolderKanban size={17} />
              <span>Scan Library</span>
              <span className="nav-badge">{scans.length}</span>
            </button>

            <button
              id="nav-studio"
              type="button"
              className={`nav-item ${tab === 'studio' ? 'active' : ''}`}
              onClick={() => {
                if (!activeScan && scans.length > 0) {
                  setActiveScan(scans[0]);
                }
                setTab('studio');
              }}
            >
              <Box size={17} />
              <span>3D Studio</span>
            </button>

            <button
              id="nav-queue"
              type="button"
              className={`nav-item ${tab === 'queue' ? 'active' : ''}`}
              onClick={() => setTab('queue')}
            >
              <Activity size={17} />
              <span>Processing Queue</span>
              {activeJobsCount > 0 && (
                <span className="nav-badge active-jobs">{activeJobsCount}</span>
              )}
            </button>
          </nav>
        </div>

        <div className="sidebar-footer">
          <div className="worker-pill">
            <div className="worker-pill-row">
              <span
                className={`status-dot ${
                  health && health.gpu_workers_online > 0 ? 'online' : 'preview'
                }`}
              />
              <span className="brand-text">
                {health && health.gpu_workers_online > 0
                  ? `${health.gpu_workers_online} GPU Worker Online`
                  : 'Local Preview Engine'}
              </span>
            </div>
            <div className="worker-pill-meta">
              {health && health.gpu_workers_online > 0
                ? health.workers[0].gpu_name
                : 'Ready for Phase 2 CUDA'}
            </div>
          </div>
        </div>
      </aside>

      <main className="app-main">
        <header className="app-topbar">
          <div className="topbar-title-group">
            <h1>{headerTitle}</h1>
          </div>
          <div className="topbar-actions">
            <button
              id="theme-toggle-btn"
              type="button"
              className="btn btn-sm"
              onClick={() => setTheme((t) => (t === 'dark' ? 'light' : 'dark'))}
              title={`Switch to ${theme === 'dark' ? 'Light' : 'Dark'} Studio Theme`}
            >
              {theme === 'dark' ? <Sun size={14} /> : <Moon size={14} />}
              {theme === 'dark' ? 'Light' : 'Dark'}
            </button>
            <button
              type="button"
              className="btn btn-sm"
              onClick={() => setTab('queue')}
              title="Inspect worker status and job logs"
            >
              <Cpu size={14} color="var(--accent-text)" />
              {health && health.gpu_workers_online > 0
                ? health.workers[0].gpu_name
                : 'Preview Pipeline'}
            </button>
            {tab !== 'capture' && (
              <button
                type="button"
                className="btn btn-primary btn-sm"
                onClick={() => handleOpenCapture('photo_scan')}
              >
                <Plus size={14} /> New Scan
              </button>
            )}
          </div>
        </header>

        {tab === 'library' && (
          <ScanLibrary
            scans={scans}
            filterMode={filterMode}
            searchQuery={searchQuery}
            onFilterModeChange={setFilterMode}
            onSearchChange={setSearchQuery}
            onOpenStudio={handleOpenStudio}
            onOpenCapture={handleOpenCapture}
            onImportDirectModel={handleImportDirectModel}
            onDeleteScan={handleDeleteScan}
          />
        )}

        {tab === 'capture' && (
          <CaptureWizard
            initialMode={captureDefaultMode}
            submitting={submitting}
            onSubmitScan={handleSubmitScan}
          />
        )}

        {tab === 'studio' && activeScan && (
          <Studio3D
            scan={activeScan}
            onBack={() => setTab('library')}
            onSaveEditorState={handleSaveEditorState}
            onToast={showToast}
          />
        )}

        {tab === 'queue' && (
          <QueueView
            scans={scans}
            health={health}
            onRefresh={loadData}
            onOpenStudio={handleOpenStudio}
          />
        )}
      </main>

      {toast && (
        <div className="toast" role="status">
          {toast}
        </div>
      )}
    </div>
  );
}

export default App;
