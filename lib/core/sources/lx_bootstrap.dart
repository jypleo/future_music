// Minimal LX host contract; scripts receive no application globals or account state.
const lxBootstrap = r'''
(() => {
  const emit = globalThis.__lxEmit, codec = globalThis.__lxCodec;
  delete globalThis.__lxEmit; delete globalThis.__lxCodec;
  let handler, sequence = 0;
  const callbacks = new Map(), timers = new Map();
  const bytes = value => typeof value === 'string'
    ? codec('encode', value, 'utf8') : Array.from(value || []);
  const buffer = {
    from: (value, encoding = 'utf8') => new Uint8Array(typeof value === 'string'
      ? codec('encode', value, encoding) : Array.from(value)),
    bufToString: (value, encoding = 'utf8') => encoding === 'binary'
      ? Array.from(value) : codec('decode', Array.from(value), encoding),
  };
  globalThis.console = Object.freeze({log(){}, info(){}, warn(){}, error(){}, debug(){}, trace(){}});
  globalThis.setTimeout = (callback, delay = 0, ...args) => {
    const id = ++sequence; timers.set(id, {fn:() => callback(...args),repeat:false});
    emit({kind:'timer', id, delay: Math.max(0, Math.min(Number(delay)||0, 60000))}); return id;
  };
  globalThis.clearTimeout = id => { timers.delete(id); emit({kind:'clearTimer',id}); };
  globalThis.setInterval = (callback, delay = 0, ...args) => {
    const id = ++sequence;
    timers.set(id, {repeat:true,fn:() => { callback(...args); if (timers.has(id)) emit({kind:'timer',id,delay:Math.max(10, Math.min(Number(delay)||0, 60000))}); }});
    emit({kind:'timer',id,delay:Math.max(10, Math.min(Number(delay)||0,60000))}); return id;
  };
  globalThis.clearInterval = globalThis.clearTimeout;
  globalThis.__lxTimer = id => {
    const cb = timers.get(id); if (cb) { if(!cb.repeat) timers.delete(id); cb.fn(); }
  };
  const events = Object.freeze({request:'request',inited:'inited',updateAlert:'updateAlert'});
  globalThis.lx = Object.freeze({
    EVENT_NAMES: events, env:'mobile', version:'2.0.0',
    currentScriptInfo: Object.freeze(globalThis.__lxScriptInfo),
    utils: Object.freeze({buffer,crypto:{
      md5: value => codec('md5', String(value)),
      randomBytes: size => new Uint8Array(codec('random', Number(size))),
      aesEncrypt: (value, mode, key, iv) => new Uint8Array(codec('aes', bytes(value),mode,bytes(key),bytes(iv))),
      rsaEncrypt: (value, key) => new Uint8Array(codec('rsa',bytes(value),key)),
    }}),
    on(event, fn) {
      if (event !== events.request || typeof fn !== 'function') throw new Error('Unsupported LX event');
      handler = fn; return Promise.resolve();
    },
    send(event, data) {
      if (event === events.inited) emit({kind:'inited', data});
      // Update alerts never download or replace executable scripts automatically.
      return Promise.resolve();
    },
    request(url, options, callback) {
      const id = ++sequence;
      callbacks.set(id, callback);
      emit({kind:'http',id,url,options:options||{}});
      const abort = () => { callbacks.delete(id); emit({kind:'cancelHttp',id}); };
      abort.abort = abort; return abort;
    },
  });
  delete globalThis.__lxScriptInfo;
  globalThis.__lxHttp = data => {
    const cb = callbacks.get(data.id); if (!cb) return; callbacks.delete(data.id);
    if (data.error) cb(new Error('音源网络请求失败'), null, null);
    else {
      if (data.response.binary) data.response.body = new Uint8Array(data.response.body);
      cb(null, data.response, data.response.body);
    }
  };
  globalThis.__lxMusic = data => {
    Promise.resolve().then(() => {
      if (!handler) throw new Error('音源未注册播放事件');
      return handler({action:'musicUrl',source:data.source,info:{type:data.type,musicInfo:data.info}});
    }).then(url => emit({kind:'result',id:data.id,url}),
      () => emit({kind:'result',id:data.id,failed:true}));
  };
})();
''';
