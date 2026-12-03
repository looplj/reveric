export const COMMUNITY_GROUPS_URL =
  'https://anonymous-api.reveric.app/v1/community/groups';

export interface QqCommunityGroup {
  type: 'qq';
  name: string;
  groupNumber: string;
  joinUrl: string;
  qrImageUrl: string | null;
}

export interface WechatCommunityGroup {
  type: 'wechat';
  name: string;
  qrImageUrl: string;
  expiresAt: string;
  expiresAtMs: number;
}

export type CommunityGroup = QqCommunityGroup | WechatCommunityGroup;

export const FALLBACK_QQ_GROUP: QqCommunityGroup = {
  type: 'qq',
  name: 'Reveric QQ 交流群 2 群',
  groupNumber: '301656164',
  joinUrl: 'https://qm.qq.com/q/CqdYioTxUA',
  qrImageUrl: null,
};

const QQ_NUMBER_RE = /^[0-9]+$/;
const QR_PATH_RE = /^\/v1\/community\/qr\/[a-zA-Z0-9][a-zA-Z0-9_-]*\.png$/;
const REQUEST_TIMEOUT_MS = 8000;

function readNonEmptyString(
  record: Record<string, unknown>,
  field: string,
): string {
  const value = record[field];
  if (typeof value !== 'string' || value.trim().length === 0) {
    throw new Error(`Invalid community field: ${field}`);
  }
  return value.trim();
}

function parseQrUrl(record: Record<string, unknown>, endpoint: string): string {
  const path = readNonEmptyString(record, 'qr_image_url');
  if (!QR_PATH_RE.test(path)) {
    throw new Error('Invalid community QR image path');
  }
  return new URL(path, endpoint).toString();
}

export function parseCommunityGroups(
  payload: unknown,
  endpoint: string = COMMUNITY_GROUPS_URL,
): CommunityGroup[] {
  if (
    typeof payload !== 'object' ||
    payload === null ||
    !Array.isArray((payload as { groups?: unknown }).groups)
  ) {
    throw new Error('Expected a community groups array');
  }

  const rawGroups = (payload as { groups: unknown[] }).groups;
  return rawGroups.map((entry): CommunityGroup => {
    if (typeof entry !== 'object' || entry === null) {
      throw new Error('Expected a community group object');
    }
    const record = entry as Record<string, unknown>;
    const name = readNonEmptyString(record, 'name');
    const type = record.type;

    if (type === 'qq') {
      const groupNumber = readNonEmptyString(record, 'group_number');
      const joinUrlStr = readNonEmptyString(record, 'join_url');
      let parsedUrl: URL;
      try {
        parsedUrl = new URL(joinUrlStr);
      } catch {
        throw new Error('Invalid QQ invite URL');
      }
      if (
        !QQ_NUMBER_RE.test(groupNumber) ||
        parsedUrl.protocol !== 'https:' ||
        parsedUrl.host !== 'qm.qq.com' ||
        parsedUrl.pathname.length <= 1
      ) {
        throw new Error('Invalid QQ invite');
      }
      const qrImageUrl =
        record.qr_image_url == null ? null : parseQrUrl(record, endpoint);
      return {
        type: 'qq',
        name,
        groupNumber,
        joinUrl: parsedUrl.toString(),
        qrImageUrl,
      };
    }

    if (type === 'wechat') {
      const qrImageUrl = parseQrUrl(record, endpoint);
      const expiresAt = readNonEmptyString(record, 'expires_at');
      const expiresAtMs = Date.parse(expiresAt);
      if (!Number.isFinite(expiresAtMs)) {
        throw new Error('Invalid WeChat expires_at');
      }
      return {
        type: 'wechat',
        name,
        qrImageUrl,
        expiresAt,
        expiresAtMs,
      };
    }

    throw new Error('Unrecognized community group type');
  });
}

export function filterActiveGroups(
  groups: readonly CommunityGroup[],
  nowMs: number = Date.now(),
): CommunityGroup[] {
  return groups.filter(
    (group) => group.type !== 'wechat' || nowMs < group.expiresAtMs,
  );
}

export async function fetchCommunityGroups(
  endpoint: string = COMMUNITY_GROUPS_URL,
): Promise<CommunityGroup[]> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), REQUEST_TIMEOUT_MS);
  try {
    const response = await fetch(endpoint, {
      headers: { Accept: 'application/json' },
      cache: 'no-store',
      signal: controller.signal,
    });
    if (!response.ok) {
      throw new Error(`HTTP ${response.status}`);
    }
    const payload: unknown = await response.json();
    return parseCommunityGroups(payload, endpoint);
  } finally {
    window.clearTimeout(timer);
  }
}
