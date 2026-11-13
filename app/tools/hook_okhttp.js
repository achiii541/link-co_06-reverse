// hook_okhttp.js v2 — 轮询等待 dex 加载，hook 后抓 app-services/geely 域请求
Java.perform(function () {
    var hooked = false;
    var attempts = 0;

    function log(m) { send(m); }

    function tryHook() {
        if (hooked) return;
        attempts++;
        try {
            var Builder = Java.use('okhttp3.Request$Builder');
            Builder.build.overload().implementation = function () {
                var req = this.build();
                try {
                    var url = req.url().toString();
                    if (url.indexOf('lynkco') !== -1 || url.indexOf('geely') !== -1) {
                        var hdrs = req.headers();
                        var names = hdrs.names();
                        var out = '=== ' + req.method() + ' ' + url.substring(0, 120) + '\n';
                        for (var i = 0; i < names.size(); i++) {
                            var n = names.get(i);
                            var v = hdrs.get(n);
                            if (v && v.length > 200) v = v.substring(0, 200) + '…';
                            out += '  ' + n + ': ' + v + '\n';
                        }
                        log(out);
                    }
                } catch (e) {}
                return req;
            };
            hooked = true;
            log('[+] HOOKED okhttp3.Request$Builder after ' + attempts + ' tries');
        } catch (e) {
            if (attempts % 5 === 1) {
                // 每 5 次报告一次 loaded 类里有没有 okhttp
                var found = [];
                Java.enumerateLoadedClasses({
                    onMatch: function (name) {
                        if (name.indexOf('okhttp') !== -1 && found.length < 8) found.push(name);
                    },
                    onComplete: function () {
                        log('[.] try ' + attempts + ' loaded okhttp classes: ' + (found.join(', ') || 'NONE'));
                    }
                });
            }
            setTimeout(tryHook, 2000);
        }
    }
    setImmediate(tryHook);
});
