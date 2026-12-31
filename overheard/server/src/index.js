import { DurableObject } from 'cloudflare:workers';
import { Hub } from './hub.js';

// One object holds every group. This app is for a handful of friends, and a
// single object means each Spotify account is only ever polled from one place.
export class HubObject extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.hub = new Hub({
      sql: (query, ...args) => ctx.storage.sql.exec(query, ...args).toArray(),
      setAlarm: (at) => ctx.storage.setAlarm(at),
      fetch: (...args) => fetch(...args),
      env,
    });
  }

  fetch(request) {
    return this.hub.handle(request);
  }

  alarm() {
    return this.hub.alarm();
  }
}

export default {
  fetch(request, env) {
    return env.HUB.get(env.HUB.idFromName('main')).fetch(request);
  },
};
