import { recognizeContent, sanitizeContent } from '../../core/src/media';
import { guidePrograms } from '../../core/src/index';

export const VIEWING_SETUP_KEY = 'yttv-desktop.viewing-setup.v1';
export const NATIVE_VIEWING_KEY = 'yttv-desktop.native-viewing.v1';

export interface ViewingSetup {
  channelId: string;
  primeUrl: string;
  layoutId: '2';
}

export interface NativeViewingRegion {
  displayId: string;
  x: number;
  y: number;
  width: number;
  height: number;
}

export type NativeViewingLayout = (NativeViewingRegion & { mode?: 'top-bottom' | 'side-by-side' }) |
  { slots: [NativeViewingRegion, NativeViewingRegion] };

export interface NativeViewingOptions {
  topProvider: 'youtubeTV' | 'primeVideo';
  layout?: NativeViewingLayout;
  programTitle?: string;
}

function sanitizeNativeViewingRegion(raw: unknown): NativeViewingRegion | undefined {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return;
  const { displayId, x, y, width, height } = raw as NativeViewingRegion;
  if (typeof displayId !== 'string' || !displayId.trim() || displayId.length > 200 || /[\x00-\x1f]/.test(displayId)) return;
  if (![x, y, width, height].every(Number.isFinite) || x < 0 || y < 0 || width <= 0 || height <= 0 ||
      x + width > 1.000001 || y + height > 1.000001) return;
  return { displayId, x, y, width, height };
}

export function sanitizeNativeViewingLayout(raw: unknown): NativeViewingLayout | undefined {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return;
  if ('slots' in raw) {
    if (Object.keys(raw).some(key => key !== 'slots') || !Array.isArray(raw.slots) || raw.slots.length !== 2) return;
    const [first, second] = raw.slots.map(sanitizeNativeViewingRegion);
    return first && second ? { slots: [first, second] } : undefined;
  }
  const region = sanitizeNativeViewingRegion(raw);
  const mode = 'mode' in raw ? raw.mode : undefined;
  if (!region || mode !== undefined && mode !== 'top-bottom' && mode !== 'side-by-side') return;
  return mode === 'side-by-side' ? { ...region, mode } : region;
}

export function sanitizeNativeViewingOptions(raw: unknown): NativeViewingOptions | undefined {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return;
  const { topProvider, layout: savedLayout, programTitle } = raw as NativeViewingOptions;
  const layout = sanitizeNativeViewingLayout(savedLayout);
  if (topProvider !== 'youtubeTV' && topProvider !== 'primeVideo' || savedLayout !== undefined && !layout ||
      programTitle !== undefined && !guidePrograms([{ title: programTitle, context: 'CURRENT' }]).length) return;
  return { topProvider, ...(layout ? { layout } : {}), ...(programTitle ? { programTitle } : {}) };
}

export function sanitizeViewingSetup(raw: unknown): ViewingSetup | undefined {
  if (!raw || typeof raw !== 'object') return;
  const { channelId, primeUrl, layoutId } = raw as Record<string, unknown>;
  if (layoutId !== '2' || typeof channelId !== 'string' || typeof primeUrl !== 'string') return;
  if (!sanitizeContent({ service: 'yttv', kind: 'live-channel', channelId })) return;
  const prime = recognizeContent(primeUrl);
  if (prime.status !== 'ok' || prime.value.service !== 'prime-video') return;
  return { channelId, primeUrl: prime.value.url, layoutId };
}
