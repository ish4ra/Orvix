// Shapes returned by the orvix_cc_* database functions. Platforms, version
// keys and countries arrive normalized (orvix_cc_platform,
// orvix_cc_version_key, orvix_cc_country); null means "not reported".
// fixtures/rpc/*.json holds real outputs for the test fixture.

export type DbHealth = {
  contract: number;
  db_now: string;
  latest: {
    installation_seen_at: string | null;
    session_heartbeat_at: string | null;
    event_at: string | null;
    error_at: string | null;
  };
  future_rows: { installations: number; sessions: number };
  approx_rows: Record<string, number> | null;
};

export type DbDailyPoint = {
  day: string;
  active_installations: number;
  sessions_started: number;
  new_installations: number;
  errors: number;
};

export type DbActivity = {
  windows: {
    now: string;
    active_5m_from: string;
    active_24h_from: string;
    active_7d_from: string;
    active_30d_from: string;
    daily_first_day: string;
    daily_timezone: "UTC";
  };
  installations_total: number;
  active_5m: number;
  active_24h: number;
  active_7d: number;
  active_30d: number;
  new_installations_24h: number;
  new_installations_7d: number;
  new_installations_30d: number;
  online_sessions: number;
  online_installations: number;
  signed_in_accounts_30d: number;
  sessions_total: number;
  sessions_30d: number;
  errors_30d: number;
  fatal_errors_30d: number;
  session_stats: {
    sessions: number;
    avg_seconds: number | null;
    median_seconds: number | null;
    p90_seconds: number | null;
    single_message_sessions: number;
    ended_explicitly: number;
    capped_sessions: number;
    future_timestamps: number;
  };
  daily: DbDailyPoint[];
};

export type DbPopulation = {
  window_days: number | null;
  from: string | null;
  installations: number;
  signed_in_installations: number;
  by_platform: { platform: string; installations: number; tv_flag: number }[];
  by_country: { country: string | null; installations: number }[];
  by_version_platform: { version: string | null; platform: string; installations: number }[];
  by_device: {
    platform: string;
    manufacturer: string | null;
    model: string | null;
    device_type: string | null;
    installations: number;
  }[];
  by_locale: { locale: string | null; installations: number }[];
  quality: {
    unknown_platform: number;
    unknown_platform_labels: string[];
    unknown_country: number;
    missing_version: number;
    form_factor_mismatch: number;
    tv_flag_inconsistent: number;
    android_without_model: number;
    future_last_seen: number;
  };
};

export type DbVersions = {
  reach: {
    version: string | null;
    installations_ever: number;
    installations_30d: number;
    sessions_total: number;
    first_seen_at: string | null;
    last_seen_at: string | null;
    by_platform: { platform: string; installations_ever: number; installations_30d: number }[];
  }[];
  daily: { day: string; version: string | null; installations: number }[];
  daily_first_day: string;
};

export type SessionState = "online" | "background" | "ended" | "lost";

export type DbLiveSession = {
  session_id: string;
  installation_id: string;
  user_id: string | null;
  state: SessionState;
  started_at: string;
  last_heartbeat_at: string;
  ended_at: string | null;
  platform: string;
  platform_raw: string | null;
  app_version: string | null;
  build_number: string | null;
  country: string | null;
  os_version: string | null;
  locale: string | null;
  is_tv: boolean;
  device_manufacturer: string | null;
  device_model: string | null;
  device_type: string | null;
};

export type DbLive = {
  window_from: string;
  counts: Record<SessionState | "total", number>;
  truncated: boolean;
  sessions: DbLiveSession[];
};

export type DbInstallation = {
  installation_id: string;
  user_id: string | null;
  first_seen_at: string;
  last_seen_at: string;
  country: string | null;
  platform: string;
  platform_raw: string | null;
  app_version: string | null;
  build_number: string | null;
  os_version: string | null;
  locale: string | null;
  is_tv: boolean;
  device_manufacturer: string | null;
  device_model: string | null;
  device_type: string | null;
  sessions_total?: number;
};

export type DbInstallationPage = { total: number; limit: number; offset: number; rows: DbInstallation[] };

export type DbInstallationDetail = {
  installation: DbInstallation;
  totals: { sessions: number; events: number; errors: number };
  accounts: { user_id: string; last_at: string; currently_linked: boolean }[];
  versions: { version: string | null; sessions: number; first_seen_at: string; last_seen_at: string }[];
  sessions: {
    session_id: string;
    user_id: string | null;
    started_at: string;
    last_heartbeat_at: string;
    ended_at: string | null;
    is_foreground: boolean;
    platform: string;
    app_version: string | null;
    build_number: string | null;
    country: string | null;
    duration_seconds: number;
  }[];
  events: {
    id: number;
    session_id: string | null;
    event_name: string;
    event_category: string;
    properties: Record<string, unknown>;
    occurred_at: string;
  }[];
  errors: DbErrorRow[];
};

export type DbAccountLink = {
  user_id: string;
  installation_id: string;
  signed_in_last_at: string;
  signed_in_first_at: string;
  sessions: number;
  sessions_30d: number;
  currently_linked: boolean;
  installation_last_seen_at: string | null;
  country: string | null;
  platform: string | null;
  app_version: string | null;
  os_version: string | null;
  is_tv: boolean | null;
  device_manufacturer: string | null;
  device_model: string | null;
  device_type: string | null;
};

export type DbAccountLinks = { total_links: number; truncated: boolean; links: DbAccountLink[] };

export type DbEvents = {
  window_days: number;
  events: number;
  by_name: { event_name: string; category: string; events: number; installations: number }[];
};

export type DbErrorRow = {
  id: number;
  occurred_at: string;
  error_type: string;
  message: string;
  fatal: boolean;
  platform: string;
  app_version: string | null;
  installation_id?: string;
  session_id: string | null;
  fingerprint: string;
  has_stack?: boolean;
  stack?: string | null;
  user_id?: string | null;
};

export type DbErrorGroup = {
  fingerprint: string;
  error_type: string;
  sample_message: string;
  errors: number;
  fatal: number;
  installations: number;
  platforms: string[];
  versions: string[];
  first_seen_at: string;
  last_seen_at: string;
  errors_all_time: number;
};

export type DbErrors = {
  window_days: number;
  since: string;
  totals: { errors: number; fatal: number; installations: number; groups: number };
  groups: DbErrorGroup[];
  groups_truncated: boolean;
  daily: { day: string; errors: number; fatal: number }[];
  recent: DbErrorRow[];
};
