import type {
  EditorState,
  HealthResponse,
  ScanDetailResponse,
  ScanItem,
  ScanMode,
  ScanSettings,
} from './types';

async function request<T>(path: string, init?: RequestInit): Promise<T> {
  const res = await fetch(path, init);
  if (!res.ok) {
    const text = await res.text();
    throw new Error(text || `Request failed (${res.status})`);
  }
  return res.json() as Promise<T>;
}

export const api = {
  health: () => request<HealthResponse>('/api/health'),

  listScans: (params?: { mode?: string; status?: string; q?: string }) => {
    const sp = new URLSearchParams();
    if (params?.mode && params.mode !== 'all') sp.set('mode', params.mode);
    if (params?.status && params.status !== 'all') sp.set('status', params.status);
    if (params?.q) sp.set('q', params.q);
    const qs = sp.toString();
    return request<{ scans: ScanItem[] }>(`/api/scans${qs ? `?${qs}` : ''}`);
  },

  getScan: (scanId: string) => request<ScanDetailResponse>(`/api/scans/${scanId}`),

  createScan: (payload: {
    title: string;
    description: string;
    mode: ScanMode;
    input_type: string;
    settings: ScanSettings;
  }) =>
    request<{ scan: ScanItem }>('/api/scans', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  uploadFiles: async (scanId: string, files: File[]) => {
    const form = new FormData();
    for (const file of files) {
      form.append('files', file);
    }
    return request<ScanDetailResponse>(`/api/scans/${scanId}/upload`, {
      method: 'POST',
      body: form,
    });
  },

  startScan: (scanId: string) =>
    request<ScanDetailResponse>(`/api/scans/${scanId}/start`, {
      method: 'POST',
    }),

  updateScan: (
    scanId: string,
    payload: {
      title?: string;
      description?: string;
      editor_state?: EditorState;
      settings?: Partial<ScanSettings>;
    }
  ) =>
    request<{ scan: ScanItem }>(`/api/scans/${scanId}`, {
      method: 'PATCH',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),

  deleteScan: (scanId: string) =>
    request<{ deleted: string }>(`/api/scans/${scanId}`, {
      method: 'DELETE',
    }),

  reprocessScan: (
    scanId: string,
    payload: {
      quad_retopology: boolean;
      target_polycount: number;
      generate_pbr: boolean;
      texture_resolution: string;
      export_formats: string[];
    }
  ) =>
    request<ScanDetailResponse>(`/api/scans/${scanId}/reprocess`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    }),
};
