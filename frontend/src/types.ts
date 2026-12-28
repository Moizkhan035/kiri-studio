export type ScanMode = 'photo_scan' | '3dgs' | 'featureless' | 'lidar';

export type ScanStatus = 'draft' | 'queued' | 'processing' | 'completed' | 'failed';

export interface ScanSettings {
  mesh_quality: 'low' | 'medium' | 'high' | 'ultra';
  texture_resolution: '1k' | '2k' | '4k' | '8k';
  ai_masking: boolean;
  quad_retopology: boolean;
  target_polycount: number;
  generate_pbr: boolean;
  generate_mesh_from_3dgs: boolean;
  auto_rigging: boolean;
  export_formats: string[];
}

export interface ScanStats {
  vertices?: number;
  triangles?: number;
  splat_count?: number;
  texture_size?: string;
  pbr_maps?: string[];
  processing_time?: string;
  file_size_mb?: number;
  topology?: string;
  pipeline_engine?: string;
}

export interface EditorState {
  crop_sphere: {
    enabled: boolean;
    radius: number;
    x: number;
    y: number;
    z: number;
    invert: boolean;
  };
  plane_slice: {
    enabled: boolean;
    axis: 'x' | 'y' | 'z';
    offset: number;
    flip: boolean;
  };
  transform: {
    scale: number;
    rotY: number;
    floorAligned: boolean;
  };
  material: {
    roughness: number;
    metalness: number;
    normalStrength: number;
  };
}

export interface ScanItem {
  id: string;
  title: string;
  description: string;
  mode: ScanMode;
  status: ScanStatus;
  stage: string;
  progress: number;
  input_count: number;
  input_type: string;
  settings: ScanSettings;
  stats: ScanStats;
  editor_state: EditorState;
  preset_model: string | null;
  output_file: string | null;
  thumbnail_url: string | null;
  error_message: string | null;
  created_at: string;
  updated_at: string;
}

export interface JobLog {
  id: number;
  scan_id: string;
  level: 'info' | 'warn' | 'error';
  stage: string;
  message: string;
  created_at: string;
}

export interface ScanDetailResponse {
  scan: ScanItem;
  input_files: string[];
  output_files: string[];
  logs: JobLog[];
}

export interface WorkerNode {
  id: string;
  name: string;
  gpu_name: string;
  vram_gb: number;
  capabilities: string[];
  status: string;
  current_scan_id: string | null;
  last_heartbeat: string;
}

export interface HealthResponse {
  status: string;
  service: string;
  gpu_workers_online: number;
  workers: WorkerNode[];
  execution_mode: 'gpu_worker' | 'local_preview_pipeline';
}
