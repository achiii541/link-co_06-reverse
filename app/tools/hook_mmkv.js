// hook_mmkv.js v3 — 加固壳 ClassLoader 感知版
'use strict';
var FOUND = false;
var hookedMmkv = false;
var hookedOkhttp = false;
var loaderSet = false;

function log(o) { send(o); }

function b64ToUtf8(s) {
    return Java.use('java.lang.String').$new(
        Java.use('android.util.Base64').decode(s, 0), 'UTF-8').toString();
}
function utf8ToB64(s) {
    return Java.use('android.util.Base64').encodeToString(
        Java.use('java.lang.String').$new(s).getBytes('UTF-8'), 2);
}

function scanOnce() {
    if (FOUND) return;
    var ranges = Process.enumerateRanges('r--');
    var pat = '61 70 70 73 65 63 72 65 74'; // "appsecret"
    for (var i = 0; i < ranges.length && !FOUND; i++) {
        var r = ranges[i];
        if (r.size > 200 * 1024 * 1024) continue;
        try {
            Memory.scan(r.base, r.size, pat, {
                onMatch: function (address, size) {
                    if (FOUND) return;
                    FOUND = true;
                    try {
                        var buf = Memory.readByteArray(address.sub(4096), 12288);
                        send({ tag: 'appsecret-found', addr: address.toString() }, buf);
                    } catch (e) {
                        send({ tag: 'appsecret-found-noread', addr: address.toString() });
                    }
                },
                onComplete: function () {}
            });
        } catch (e) {}
    }
    if (!FOUND) setTimeout(scanOnce, 5000);
}

function tryHookWithLoader() {
    if (hookedMmkv && hookedOkhttp) return;
    var loaders;
    try {
        loaders = Java.enumerateClassLoadersSync();
    } catch (e) { log({ tag: 'enum-err', err: String(e) }); return; }
    for (var i = 0; i < loaders.length; i++) {
        var ld = loaders[i];
        // MMKV
        if (!hookedMmkv) {
            try {
                ld.loadClass('com.tencent.mmkv.MMKV');
                Java.classFactory.loader = ld;
                var MMKV = Java.use('com.tencent.mmkv.MMKV');
                MMKV.decodeString.overloads.forEach(function (ov) {
                    ov.implementation = function () {
                        var r = ov.apply(this, arguments);
                        try {
                            if (r != null && r.length !== undefined && r.length > 500 && r.indexOf('eyJ') >= 0) {
                                var key = String(arguments[0]);
                                log({ tag: 'jwt-read', key: key, len: r.length });
                                var parts = r.split('.');
                                if (parts.length === 3) {
                                    var p = parts[1].replace(/-/g, '+').replace(/_/g, '/');
                                    while (p.length % 4) p += '=';
                                    var json = JSON.parse(b64ToUtf8(p));
                                    json.exp = Math.floor(Date.now() / 1000) - 7200;
                                    parts[1] = utf8ToB64(JSON.stringify(json))
                                        .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
                                    log({ tag: 'jwt-tampered' });
                                    return parts.join('.');
                                }
                            }
                        } catch (e) {}
                        return r;
                    };
                });
                hookedMmkv = true;
                log({ tag: 'mmkv-hooked', loaderIdx: i });
            } catch (e) { /* 该 loader 没有 MMKV */ }
        }
        // okhttp
        if (!hookedOkhttp) {
            try {
                ld.loadClass('okhttp3.Request$Builder');
                Java.classFactory.loader = ld;
                var Builder = Java.use('okhttp3.Request$Builder');
                Builder.build.overload().implementation = function () {
                    var req = this.build();
                    try {
                        var url = req.url().toString();
                        if (url.indexOf('lynkco') !== -1 || url.indexOf('geely') !== -1) {
                            var hdrs = req.headers();
                            var names = hdrs.names();
                            var out = '=== ' + req.method() + ' ' + url.substring(0, 120) + '\n';
                            for (var k = 0; k < names.size(); k++) {
                                var n = names.get(k);
                                var v = hdrs.get(n);
                                if (v && v.length > 220) v = v.substring(0, 220) + '…';
                                out += '  ' + n + ': ' + v + '\n';
                            }
                            log({ tag: 'req', text: out });
                        }
                    } catch (e) {}
                    return req;
                };
                hookedOkhttp = true;
                log({ tag: 'okhttp-hooked', loaderIdx: i });
            } catch (e) { /* 没有 okhttp */ }
        }
        if (hookedMmkv && hookedOkhttp) return;
    }
}

Java.perform(function () {
    log({ tag: 'java-ready', loaders: Java.enumerateClassLoadersSync().length });
    var n = 0;
    var timer = setInterval(function () {
        n++;
        try { tryHookWithLoader(); } catch (e) {}
        if ((hookedMmkv && hookedOkhttp) || n > 60) {
            clearInterval(timer);
            log({ tag: 'hook-done', mmkv: hookedMmkv, okhttp: hookedOkhttp, tries: n });
        }
    }, 3000);
    setTimeout(scanOnce, 10000);
});
