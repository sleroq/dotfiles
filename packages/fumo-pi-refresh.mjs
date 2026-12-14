import { ModelRuntime } from '@earendil-works/pi-coding-agent';
import { createFumoProvider } from './index.js';

const runtime = await ModelRuntime.create({ refreshOnCreate: false });
runtime.registerNativeProvider(createFumoProvider({ baseUrl: process.env.FUMO_BASE_URL }));
async function refreshCatalog() {
  const result = await runtime.refresh({ providers: ['fumo'], allowNetwork: true, force: true });
  if (result.aborted || result.errors.size > 0) {
    throw new AggregateError(result.errors.values(), 'Fumo model catalog refresh failed');
  }
}

await refreshCatalog();
if (runtime.getModels('fumo').length === 0) {
  // Registration's cache-only refresh can silently cancel the first network refresh.
  await refreshCatalog();
  if (runtime.getModels('fumo').length === 0) {
    throw new Error('Fumo model catalog is empty after refresh and retry');
  }
}
