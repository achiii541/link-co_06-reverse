/* Loads the retained Remix model into LINK.apk's unchanged exterior presentation controller. */
(function () {
    'use strict';
    const params = new URLSearchParams(location.search);
    const host = document.getElementById('viewport');
    const canvas = document.createElement('canvas');
    canvas.id = 'vehicle';
    canvas.setAttribute('aria-label', '拖动查看领克 06 Remix Hero 三维车模');
    host.appendChild(canvas);
    let app, ready = false, failed = false, deadline;
    const paints = new Set(['green', 'pink', 'white', 'gray', 'lime', 'bayblue', 'gemblue']);
    let selectedPaint = paints.has(params.get('paint')) ? params.get('paint') : 'green';

    function notify(method, value) {
        if (window.HeroHost && typeof HeroHost[method] === 'function') HeroHost[method](String(value));
    }
    function fallback(error) {
        if (failed || ready) return;
        failed = true; clearTimeout(deadline);
        document.body.dataset.modelState = 'fallback';
        notify('failed', error);
        const address = new URL(params.get('fallback') || 'car.html', location.href);
        if (address.origin === location.origin && address.pathname.endsWith('/car.html')) location.replace(address.href);
    }
    function boundsOf(node) {
        node.syncHierarchy();
        let box;
        for (const component of node.findComponents('render')) for (const mesh of component.meshInstances) {
            if (!box) box = mesh.aabb.clone(); else box.add(mesh.aabb);
        }
        if (!box || !Number.isFinite(box.halfExtents.lengthSq()) || box.halfExtents.lengthSq() === 0) throw new Error('Model bounds unavailable');
        return box;
    }
    function reparentKeepingWorld(node, parent) {
        const world = node.getWorldTransform().clone();
        const local = new pc.Mat4().mul2(parent.getWorldTransform().clone().invert(), world);
        node.reparent(parent);
        node.setLocalPosition(local.getTranslation());
        node.setLocalEulerAngles(local.getEulerAngles());
        node.setLocalScale(local.getScale());
    }
    function resize() {
        if (!app) return;
        app.resizeCanvas(Math.max(1, document.documentElement.clientWidth), Math.max(1, document.documentElement.clientHeight));
        app.renderNextFrame = true;
    }
    async function boot() {
        const graphicsDeviceOptions = { alpha: true, antialias: true, premultipliedAlpha: true };
        if (/Android/i.test(navigator.userAgent)) {
            graphicsDeviceOptions.preferWebGl2 = false;
            graphicsDeviceOptions.deviceTypes = [pc.DEVICETYPE_WEBGL1];
        }
        app = new pc.Application(canvas, { graphicsDeviceOptions });
        app.graphicsDevice.maxPixelRatio = Math.min(devicePixelRatio, 3);
        app.setCanvasResolution(pc.RESOLUTION_AUTO);
        app.setCanvasFillMode(pc.FILLMODE_NONE);
        app.autoRender = false;
        const camera = new pc.Entity('Vehicle camera');
        camera.addComponent('camera', { fov: 24, nearClip: .1, farClip: 100, clearColor: new pc.Color(0, 0, 0, 0) });
        app.root.addChild(camera);
        for (const [name, angles, intensity] of [['KEYLight', [91.05094, -12.33619, 85.09245], .5],
            ['fillLight', [110.33104, 42.68606, 180], .3]]) {
            const light = new pc.Entity(name);
            light.addComponent('light', { type: 'directional', color: new pc.Color(1, 1, 1), intensity, castShadows: false });
            light.setEulerAngles(...angles); app.root.addChild(light);
        }
        deadline = setTimeout(() => fallback('The local model could not be loaded in time'), 18000);
        const [materials, asset] = await Promise.all([RemixMaterials.load(app), new Promise((resolve, reject) =>
            app.assets.loadFromUrl('models/lynkco06-remix-hero-2023.glb', 'container', (error, value) => error ? reject(error) : resolve(value)))]);
        if (failed) return;
        const model = asset.resource.instantiateRenderEntity();
        const car = new pc.Entity('Remix exterior');
        app.root.addChild(car); car.addChild(model);
        const bounds = boundsOf(car), size = bounds.halfExtents.clone().mulScalar(2);
        model.setLocalPosition(-bounds.center.x, -bounds.center.y + size.y / 2, -bounds.center.z);
        car.syncHierarchy();
        // The original controller spins axles during its drive/brake entrance.
        for (const axle of ['FTires', 'BTires']) {
            const part = car.findByName('Lynkco06_' + axle);
            if (part) { reparentKeepingWorld(part, car); part.name = 'Remix_' + axle + '.glb'; }
        }
        materials.prepare(car);
        if (!materials.paintMaterials.size) throw new Error('Paint01 material not found');
        materials.paint(selectedPaint); materials.theme();
        const parts = { trunk: false };
        window.CarScene = { app, camera, car, size, ready: true,
            setPaintModel() {}, setRoof() {},
            setTheme(theme) { document.body.dataset.theme = theme; materials.theme(); },
            control(name, value) { if (name === 'trunk') parts.trunk = !!value; },
            get states() { return { trunk: parts.trunk }; }
        };
        addEventListener('car3d-ready', () => {
            clearTimeout(deadline); ready = true;
            Car.setDisplayPaint = requested => {
                if (!paints.has(requested)) return;
                selectedPaint = requested; materials.paint(requested);
                document.body.dataset.paint = requested;
            };
            document.body.dataset.modelState = 'ready';
            document.body.dataset.model = 'remix';
            document.body.dataset.paint = selectedPaint;
            document.body.dataset.paintMaterials = String(materials.paintMaterials.size);
            document.body.dataset.meshes = String(model.findComponents('render').length);
            document.body.dataset.reflections = 'original-website';
            document.body.dataset.presentation = 'LINK.apk';
            notify('ready', '[]');
        }, { once: true });
        addEventListener('resize', resize);
        document.addEventListener('visibilitychange', () => { if (!document.hidden) app.renderNextFrame = true; });
        canvas.addEventListener('webglcontextlost', event => { event.preventDefault(); ready = false; fallback('WebGL context lost'); });
        resize();
        dispatchEvent(new Event('car-ready'));
        app.start();
    }
    boot().catch(fallback);
}());
