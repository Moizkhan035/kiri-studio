import React, { useEffect, useState } from 'react';
import { CheckCircle2, Cpu, Play, RefreshCw, Server, Terminal } from 'lucide-react';
import { api } from '../api';
import type { HealthResponse, JobLog, ScanItem } from '../types';
import { MODE_LABELS } from './ScanLibrary';

interface QueueViewProps {
  scans: ScanItem[];
  health: HealthResponse | null;
  onRefresh: () => void;
  onOpenStudio: (scan: ScanItem) => void;
}

export const QueueView: React.FC<QueueViewProps> = ({
  scans,
  health,
  onRefresh,
  onOpenStudio,
}) => {
  const [selectedId, setSelectedId] = useState<string | null>(scans[0]?.id ?? null);
  const [logs, setLogs] = useState<JobLog[]>([]);

  useEffect(() => {
    if (!selectedId && scans.length > 0) {
      setSelectedId(scans[0].id);
    }
  }, [scans, selectedId]);

  useEffect(() => {
    if (!selectedId) return;
    let active = true;
    const loadLogs = async () => {
      try {
        const res = await api.getScan(selectedId);
        if (active) setLogs(res.logs);
      } catch {
        // ignore transient polling error
      }
    };
    loadLogs();
    const timer = setInterval(loadLogs, 1500);
    return () => {
      active = false;
      clearInterval(timer);
    };
  }, [selectedId]);

  const selectedScan = scans.find((s) => s.id === selectedId) || null;

  return (
    <div className="workspace-scroll">
      <div className="queue-layout">
        <section className="panel-card">
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 14 }}>
            <div>
              <h2>Reconstruction Queue</h2>
              <p className="panel-subtitle" style={{ marginBottom: 0 }}>
                Live pipeline stages across Photogrammetry, 3DGS, and Neural Surface jobs.
              </p>
            </div>
            <button type="button" className="btn btn-sm" onClick={onRefresh}>
              <RefreshCw size={13} /> Refresh
            </button>
          </div>

          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
            {scans.map((scan) => (
              <div
                key={scan.id}
                onClick={() => setSelectedId(scan.id)}
                style={{
                  background: selectedId === scan.id ? 'var(--bg-control)' : 'var(--bg-elevated)',
                  border: `1px solid ${selectedId === scan.id ? 'var(--accent)' : 'var(--border-subtle)'}`,
                  borderRadius: 'var(--radius-md)',
                  padding: '12px 14px',
                  cursor: 'pointer',
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', gap: 10, marginBottom: 8 }}>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <span className={`mode-tag mode-${scan.mode}`}>{MODE_LABELS[scan.mode]}</span>
                    <strong style={{ fontSize: 13.5 }}>{scan.title}</strong>
                  </div>
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                    <span style={{ fontFamily: 'var(--font-mono)', fontSize: 11.5, color: 'var(--text-secondary)' }}>
                      {scan.stage.replaceAll('_', ' ')} ({scan.progress}%)
                    </span>
                    {scan.status === 'completed' && (
                      <button
                        type="button"
                        className="btn btn-primary btn-sm"
                        onClick={(e) => {
                          e.stopPropagation();
                          onOpenStudio(scan);
                        }}
                      >
                        <Play size={12} /> Open
                      </button>
                    )}
                  </div>
                </div>
                <div className="progress-bar-track">
                  <div className="progress-bar-fill" style={{ width: `${scan.progress}%` }} />
                </div>
              </div>
            ))}
          </div>

          {selectedScan && (
            <div style={{ marginTop: 18 }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: 7, fontSize: 12.5, fontWeight: 700, marginBottom: 8 }}>
                <Terminal size={14} color="#14b8a6" />
                <span>Job Logs — {selectedScan.title}</span>
              </div>
              <div className="log-terminal">
                {logs.length === 0 ? (
                  <div style={{ color: 'var(--text-muted)' }}>No logs recorded yet.</div>
                ) : (
                  logs.map((log) => (
                    <div key={log.id} className="log-line">
                      <span className="log-stage">[{log.stage}]</span>
                      <span className={log.level === 'warn' ? 'log-warn' : log.level === 'error' ? 'log-error' : ''}>
                        {log.message}
                      </span>
                    </div>
                  ))
                )}
              </div>
            </div>
          )}
        </section>

        <aside style={{ display: 'flex', flexDirection: 'column', gap: 18 }}>
          <section className="panel-card">
            <div style={{ display: 'flex', alignItems: 'center', gap: 8, marginBottom: 8 }}>
              <Server size={16} color="#14b8a6" />
              <h2 style={{ margin: 0 }}>GPU Worker Nodes</h2>
            </div>
            <p className="panel-subtitle">
              Phase 2 Docker CUDA workers automatically register here via heartbeat and claim queued scans.
            </p>

            {health && health.workers.length > 0 ? (
              health.workers.map((w) => (
                <div
                  key={w.id}
                  style={{
                    background: 'var(--bg-elevated)',
                    border: '1px solid var(--border-subtle)',
                    borderRadius: 'var(--radius-md)',
                    padding: 12,
                    marginBottom: 10,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 700 }}>
                    <CheckCircle2 size={15} color="#10b981" />
                    <span>{w.gpu_name}</span>
                  </div>
                  <div style={{ fontSize: 12, color: 'var(--text-secondary)', fontFamily: 'var(--font-mono)', marginTop: 4 }}>
                    {w.vram_gb} GB VRAM • {w.status} • {w.capabilities.join(', ')}
                  </div>
                </div>
              ))
            ) : (
              <div
                style={{
                  background: 'var(--bg-elevated)',
                  border: '1px solid var(--border-subtle)',
                  borderRadius: 'var(--radius-md)',
                  padding: 14,
                }}
              >
                <div style={{ display: 'flex', alignItems: 'center', gap: 8, fontWeight: 700, color: '#fcd34d', marginBottom: 6 }}>
                  <Cpu size={15} />
                  <span>Local Preview Mode Active</span>
                </div>
                <p style={{ margin: 0, fontSize: 12.5, color: 'var(--text-secondary)', lineHeight: 1.55 }}>
                  No external NVIDIA CUDA worker is currently connected. Uploads run through the built-in preview pipeline so you can test the full workflow right now.
                </p>
              </div>
            )}
          </section>

          <section className="panel-card">
            <h2>Phase 2 Reconstruction Worker</h2>
            <p className="panel-subtitle">
              Optimized for AMD Ryzen 7 7000 (16-thread CPU) or NVIDIA CUDA GPUs:
            </p>
            <div className="code-block">{`# AMD Ryzen 7 7000 Series (CPU + AVX-512)
docker compose --profile cpu up --build

# NVIDIA GPU (CUDA acceleration)
docker compose --profile gpu up --build

# Worker engines included:
# COLMAP + OpenMVS + OpenSplat + rembg`}</div>
          </section>
        </aside>
      </div>
    </div>
  );
};
