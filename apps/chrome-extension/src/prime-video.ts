import { providerNamespace } from './provider-content';
import { recognizeContent, type PlayerBinding } from '../../../packages/core/src/media';
import { createProviderConnection } from './provider-connection';
export const PRIME_VIDEO_ACCESS: chrome.permissions.Permissions = { permissions: ['scripting'], origins: ['https://www.primevideo.com/*'] };
export const PRIME_VIDEO_NAMESPACE = providerNamespace('prime-video');
function exactPrimeVideoContent(url?: string) {
  const result = recognizeContent(url ?? '');
  return result.status === 'ok' && result.value.service === 'prime-video' && result.value.url === url ? result.value : undefined;
}
export const primeVideoContent = (url?: string) => url?.startsWith('https://www.primevideo.com/') ? exactPrimeVideoContent(url) : undefined;
export const amazonPrimeVideoContent = (url?: string) => url?.startsWith('https://www.amazon.com/') ? exactPrimeVideoContent(url) : undefined;
export const createPrimeVideoConnection = (api: typeof chrome, revoked: (id: number) => void, current: (b: PlayerBinding) => boolean = () => true) =>
  createProviderConnection({ service: 'prime-video', access: PRIME_VIDEO_ACCESS, namespace: PRIME_VIDEO_NAMESPACE, script: 'prime-video-content.js', accessError: 'PRIME_VIDEO_ACCESS_REQUIRED', content: primeVideoContent }, api, revoked, current);
