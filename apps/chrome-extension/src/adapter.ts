import { validQueueIntent } from './mixed-workspace';
import type { QueueIntent } from '../../../packages/core/src/media';
import { isManagedFeedCount } from '../../../packages/quadbox/src/policy';
import { validRect, contains, isLayoutMode, validCustomSlots } from '../../../packages/quadbox/src/geometry';
export { createDOMAdapter, type AdapterObservation, type DOMAdapter } from '../../../packages/yttv-adapter/src/index';
import type { AdapterObservation } from '../../../packages/yttv-adapter/src/index';
import { validPreferencePatch, type Preferences } from '../../../packages/storage/src/index';
export const MESSAGE_NAMESPACE = 'yttv-desktop.v1';
export type Command =
  | { type: 'QUEUE'; intent: QueueIntent }
  | { type: 'START_SESSION'; channelId: string; primeUrl: string; layoutId: '2' }
  | { type: 'RETRY_SESSION_PRIME' }
  | { type: 'SCAN_LIVE_GUIDE'; channelId?: string }
  | { type: 'TUNE_LIVE_CHANNEL'; channelId: string; programTitle?: string }
  | { type: 'AUTO_CONNECT' | 'SAVE_CURRENT_LAYOUT' | 'NEW_SHOW' | 'OPEN_REMOTE' | 'RECONNECT_MAIN' | 'START_WORKSPACE' | 'RETURN_MAIN' | 'ARRANGE' | 'APPLY_LAYOUT' | 'GET_AREA_PICKER' | 'CANCEL_AREA_PICKER' }
  | ({ type: 'OPEN_AREA_PICKER' } & import('./area-picker-session').AreaPickerConfig)
  | { type: 'SAVE_AREA_PICKER'; area: import('../../../packages/quadbox/src/geometry').Rect; customSlots?: import('../../../packages/quadbox/src/geometry').Rect[] }
  | { type: 'CHOOSE_MAIN' | 'CONNECT_YOUTUBE' | 'CONNECT_PRIME_VIDEO' | 'CONNECT_NETFLIX'; tabId: number }
  | { type: 'CONNECT_PANE'; tabId: number; verify?: boolean }
  | { type: 'FOCUS_PANE'; paneId: string }
  | { type: 'AUTO_ARRANGE'; enabled: boolean }
  | { type: 'SET_TV_AREA'; workArea: import('../../../packages/quadbox/src/geometry').Rect; area: import('../../../packages/quadbox/src/geometry').Rect; displayId?: string; layout?: import('../../../packages/quadbox/src/geometry').LayoutMode; customSlots?: import('../../../packages/quadbox/src/geometry').Rect[]; plannedCount?: number }
  | { type: 'REFRESH_CHANNELS' | 'GET_SNAPSHOT' | 'PREVIOUS' | 'MUTE' | 'REFRESH' | 'RESTORE_LAYOUT' | 'OPEN_NATIVE_GUIDE' | 'FOCUS_MAIN' }
  | { type: 'WATCH_PROGRAM' | 'ADD_PROGRAM'; channelId: string; title: string; observedAt: string }
  | { type: 'REPLACE_PROGRAM'; paneId: string; channelId: string; title: string; observedAt: string }
  | { type: 'DUPLICATE_PANE'; paneId: string }
  | { type: 'PLAYBACK'; paneId: string; playing: boolean }
  | { type: 'PLAYER_PLAYBACK'; playerKey: string; playing: boolean; mutedStart?: boolean }
  | { type: 'AUDIO' | 'PLAYER_AUDIO'; paneId?: string; muted?: boolean; volume?: number; playerKey?: string }
  | { type: 'NATIVE_VOLUME_INPUT'; playerKey: string; observation?: AdapterObservation }
  | { type: 'OBSERVE'; observation: AdapterObservation; playerKey?: string }
  | { type: 'NAVIGATE'; channelId: string }
  | { type: 'PREFERENCE'; patch: Partial<Preferences> }
  | { type: 'CREATE_PANE'; channelId: string }
  | { type: 'REPLACE_PANE'; paneId: string; channelId: string }
  | { type: 'SELECT_PANE' | 'EXPAND_PANE' | 'REMOVE_PANE'; paneId: string }
  | { type: 'SET_DRAWER_STATE'; opened: boolean }
  | { type: 'GET_DRAWER_STATE' }
  | { type: 'GET_OBSERVATION'; connectionNonce?: string }
  | { type: 'STATE_CHANGED' | 'TOGGLE_DESKTOP' | 'HIDE_DESKTOP' };
export const envelope = (command: Command) => ({ namespace: MESSAGE_NAMESPACE, ...command });
export const isMessage = (value: unknown): value is Command & { namespace: string } =>
  Boolean(value && typeof value === 'object' && (value as Record<string, unknown>).namespace === MESSAGE_NAMESPACE && typeof (value as Record<string, unknown>).type === 'string');

/** Runtime TypeScript assertions are not validation. Bound IPC before privileged work. */
export function validCommand(value: unknown): value is Command {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return false;
  const row = value as Record<string, unknown>;
  if (Object.keys(row).length > 8) return false;
  try { if (JSON.stringify(row).length > 512_000) return false; } catch { return false; }
  const id = (v: unknown) => typeof v === 'string' && Boolean(v.trim()) && v.length <= 200 && !/[\x00-\x1f]/.test(v);
  const observation = (v: unknown) => {
    if (!v || typeof v !== 'object' || Array.isArray(v)) return false;
    const raw = v as Record<string, unknown>;
    return Array.isArray(raw.guide) && raw.guide.length <= 500 && typeof raw.observedAt === 'string' &&
      raw.observedAt.length <= 40 && Number.isFinite(Date.parse(raw.observedAt)) && Boolean(raw.playback && typeof raw.playback === 'object');
  };
  switch (row.type) {
    case 'QUEUE': return Object.keys(row).every(k => ['namespace', 'type', 'intent'].includes(k)) && validQueueIntent(row.intent);
    case 'START_SESSION': return id(row.channelId) && row.layoutId === '2' && typeof row.primeUrl === 'string' && row.primeUrl.length <= 2048 &&
      Object.keys(row).every(k => ['namespace', 'type', 'channelId', 'primeUrl', 'layoutId'].includes(k));
    case 'RETRY_SESSION_PRIME': return Object.keys(row).every(k => ['namespace', 'type'].includes(k));
    case 'SCAN_LIVE_GUIDE': return row.channelId === undefined || id(row.channelId);
    case 'TUNE_LIVE_CHANNEL': return id(row.channelId) && (row.programTitle === undefined ||
      typeof row.programTitle === 'string' && Boolean(row.programTitle.trim()) && row.programTitle.length <= 300 && !/[\x00-\x1f]/.test(row.programTitle));
    case 'AUTO_CONNECT': case 'SAVE_CURRENT_LAYOUT': case 'NEW_SHOW': case 'OPEN_REMOTE': case 'RECONNECT_MAIN': case 'START_WORKSPACE': case 'RETURN_MAIN': case 'ARRANGE': case 'APPLY_LAYOUT': case 'GET_AREA_PICKER': case 'CANCEL_AREA_PICKER': return true;
    case 'CONNECT_PANE': return Number.isSafeInteger(row.tabId) && (row.tabId as number) > 0 && (row.verify === undefined || typeof row.verify === 'boolean');
    case 'CHOOSE_MAIN': case 'CONNECT_YOUTUBE': case 'CONNECT_PRIME_VIDEO': case 'CONNECT_NETFLIX': return Number.isSafeInteger(row.tabId) && (row.tabId as number) > 0;
    case 'OPEN_AREA_PICKER': return validRect(row.workArea) && id(row.displayId) && isLayoutMode(row.mode) && isManagedFeedCount(row.count) && (row.area === undefined || validRect(row.area) && contains(row.workArea, row.area)) && (row.slots === undefined || validCustomSlots(row.slots, Number(row.count)));
    case 'SAVE_AREA_PICKER': return validRect(row.area) && (row.customSlots === undefined || validCustomSlots(row.customSlots));
    case 'AUTO_ARRANGE': return typeof row.enabled === 'boolean';
    case 'SET_TV_AREA': return validRect(row.workArea) && validRect(row.area) && contains(row.workArea, row.area) && (row.displayId === undefined || id(row.displayId)) && (row.layout === undefined || isLayoutMode(row.layout)) && (row.plannedCount === undefined || isManagedFeedCount(row.plannedCount)) && (row.customSlots === undefined || validCustomSlots(row.customSlots, row.plannedCount as number | undefined));
    case 'REFRESH_CHANNELS': case 'GET_SNAPSHOT': case 'PREVIOUS': case 'MUTE': case 'REFRESH':
    case 'RESTORE_LAYOUT': case 'OPEN_NATIVE_GUIDE': case 'FOCUS_MAIN': case 'GET_DRAWER_STATE':
    case 'GET_OBSERVATION': return row.connectionNonce === undefined || id(row.connectionNonce);
    case 'STATE_CHANGED': case 'TOGGLE_DESKTOP': case 'HIDE_DESKTOP': return true;
    case 'NAVIGATE': return id(row.channelId);
    case 'DUPLICATE_PANE': case 'FOCUS_PANE': case 'SELECT_PANE': case 'EXPAND_PANE': case 'REMOVE_PANE': return id(row.paneId);
    case 'CREATE_PANE': case 'REPLACE_PANE': return id(row.channelId) &&
      row.eventId === undefined && (row.type !== 'REPLACE_PANE' || id(row.paneId));
    case 'SET_DRAWER_STATE': return typeof row.opened === 'boolean';
    case 'OBSERVE': return observation(row.observation) && (row.playerKey === undefined || id(row.playerKey));
    case 'NATIVE_VOLUME_INPUT': return id(row.playerKey) && (row.observation === undefined || observation(row.observation));
    case 'WATCH_PROGRAM': case 'ADD_PROGRAM': case 'REPLACE_PROGRAM': return (row.type !== 'REPLACE_PROGRAM' || id(row.paneId)) && id(row.channelId) && typeof row.title === 'string' &&
      row.title.length > 0 && row.title.length <= 300 && typeof row.observedAt === 'string' && row.observedAt.length <= 40 && Number.isFinite(Date.parse(row.observedAt));
    case 'PLAYBACK': return id(row.paneId) && typeof row.playing === 'boolean';
    case 'PLAYER_PLAYBACK': return id(row.playerKey) && typeof row.playing === 'boolean' && (row.mutedStart === undefined || row.mutedStart === true);
    case 'AUDIO': case 'PLAYER_AUDIO': return (row.paneId === undefined || id(row.paneId)) && (row.muted !== undefined || row.volume !== undefined) &&
      (row.muted === undefined || typeof row.muted === 'boolean') && (row.playerKey === undefined || id(row.playerKey)) &&
      (row.volume === undefined || typeof row.volume === 'number' && Number.isFinite(row.volume) && row.volume >= 0 && row.volume <= 1);
    case 'PREFERENCE': return validPreferencePatch(row.patch);
    default: return false;
  }
}
