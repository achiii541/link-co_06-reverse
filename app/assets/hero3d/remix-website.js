/* Original 06 Remix exterior paint shader, material settings and HDR reflections. */
window.RemixMaterials = {
    async load(app) {
        async function json(url) {
            const response = await fetch(url);
            if (!response.ok) throw new Error('Render resource unavailable: ' + url);
            return response.json();
        }
        function loadAsset(name, type, url, data) {
            return new Promise((resolve, reject) => {
                const asset = new pc.Asset(name, type, { url }, data || {});
                asset.once('load', () => resolve(asset));
                asset.once('error', reject);
                app.assets.add(asset); app.assets.load(asset);
            });
        }
        const [manifest, definition, cube] = await Promise.all([
            json('website/render.json'), json('website/paint-shader.json'),
            loadAsset('Original HDR01', 'cubemap', 'assets/relive/cubemaps/38088584_HDR01.dds', { rgbm: false })
        ]);
        const maps = new Map(await Promise.all(Object.entries(manifest.textures).map(async ([id, filename]) => {
            const asset = await loadAsset(filename, 'texture', 'website/' + filename);
            return [id, asset.resource];
        })));
        const shader = new pc.Shader(app.graphicsDevice, { attributes: definition.attributes,
            vshader: definition.vshader,
            fshader: definition.fshader.replace('precision highp float;', 'precision ' + app.graphicsDevice.precision + ' float;') });
        const paintMaterials = new Set();
        const paintEntries = [];
        const rimMaterials = new Map();   // 轮毂材质：name -> material（供配色覆盖）
        const cubemaps = cube.resources.slice(1);
        if (cubemaps.length !== 6 || cubemaps.some(texture => !texture)) throw new Error('Original HDR reflection is incomplete');
        const vectorFields = new Set(['ambient', 'diffuse', 'specular', 'emissive']);
        const skipped = new Set(['name', 'shader', 'cubeMapProjectionBox', 'color', 'mappingFormat']);
        function applyStandard(material, name, noAo) {
            const settings = manifest.materials[name];
            if (!settings) return;
            for (const [key, value] of Object.entries(settings)) {
                if (skipped.has(key) || key.endsWith('Map') || key.endsWith('MapTiling') || key.endsWith('MapOffset')) continue;
                if (!(key in material)) continue;
                if (vectorFields.has(key)) material[key].set(...value);
                else if (typeof value === 'number' || typeof value === 'boolean' || typeof value === 'string') material[key] = value;
            }
            if (settings.cubeMap) {
                material.cubeMap = cubemaps[0];
                material.prefilteredCubemaps = cubemaps;
            }
            if (settings.sphereMap) material.sphereMap = maps.get(String(settings.sphereMap));
            if (noAo) material.aoMap = null;
            material.update();
        }
        function applyPaint(entry, settings) {
            const material = entry.material;
            for (const [key, value] of Object.entries(settings)) {
                if (!key.startsWith('_') || key.endsWith('Map') || key.endsWith('Tiling') || key.endsWith('Offset') || key.includes('UVSelect')) continue;
                material.setParameter(key, Array.isArray(value) && /Color$|Specular$/.test(key) ? value.slice(0, 3) : value);
            }
            material.setParameter('aoMap', entry.ao || maps.get('38089046'));
            material.setParameter('aoUVSelect', entry.ao ? 2 : 0);
            material.setParameter('specularMaskMap', maps.get(String(settings._SpecularMaskMap)) || maps.get('38089046'));
            material.setParameter('specUVSelect', settings._SpecUVSelect || 0);
            material.setParameter('aoTillingOffset', [1, 1, 1, 1]);
            material.setParameter('tiehuaUVSelect', 0);
            for (const uniform of ['tiehuaBaseTint', 'tiehuaEdgeTint', 'tiehuaCandyTint']) material.setParameter(uniform, [1, 1, 1, 1]);
            material.setParameter('light_direction', [.08357302099, .97332948446, .21364742517]);
            material.setParameter('_LightColor', [.5, .5, .5]);
            material.setParameter('light_direction2', [-.7350795865, 0, -.6779807806]);
            material.setParameter('_LightColor2', [.3, .3, .3]);
            for (let index = 0; index < 6; index++) material.setParameter('envMap' + index, cubemaps[index]);
            material.diffuse = new pc.Color(...settings._Color.slice(0, 3));
            material.update();
        }
        return {
            paintMaterials,
            prepare(car) {
                const cache = new Map();
                for (const component of car.findComponents('render')) for (const mesh of component.meshInstances) {
                    const source = mesh.material, name = source.name.replace(' (no AO UV)', '');
                    if (!cache.has(source)) {
                        if (manifest.presets.green[name]) {
                            const material = new pc.Material();
                            material.name = name; material.shader = shader; material.cull = source.cull;
                            material.blendType = pc.BLEND_NONE;
                            const entry = { material, name, ao: source.aoMap };
                            paintEntries.push(entry);
                            if (name === 'Paint01') paintMaterials.add(material);
                            applyPaint(entry, manifest.presets.green[name]);
                            cache.set(source, material);
                        } else {
                            applyStandard(source, name, source.name.includes('(no AO UV)'));
                            if (/^Rim/.test(name)) rimMaterials.set(name, source);
                            cache.set(source, source);
                        }
                    }
                    mesh.material = cache.get(source);
                }
            },
            paint(name) {
                const preset = manifest.presets[name];
                if (!preset) return;
                for (const entry of paintEntries) { const layer = preset[entry.name] || manifest.presets.green[entry.name]; if (layer) applyPaint(entry, layer); }
                // 轮毂颜色：配色带 rims 覆盖时套用，否则恢复原厂值
                for (const [rimName, material] of rimMaterials) {
                    const base = manifest.materials[rimName] || {};
                    const ov = (preset.rims && preset.rims[rimName]) || {};
                    const pick = (k, fallback) => (ov[k] !== undefined ? ov[k] : (base[k] !== undefined ? base[k] : fallback));
                    const d = pick('diffuse', [0.666, 0.666, 0.666]);
                    if (Array.isArray(d) && material.diffuse) material.diffuse.set(d[0], d[1], d[2]);
                    const sp = pick('specular', [0.23, 0.23, 0.23]);
                    if (Array.isArray(sp) && material.specular) material.specular.set(sp[0], sp[1], sp[2]);
                    material.metalness = pick('metalness', material.metalness);
                    material.shininess = pick('shininess', material.shininess);
                    material.useMetalness = pick('useMetalness', material.useMetalness);
                    material.reflectivity = pick('reflectivity', material.reflectivity);
                    material.update();
                }
                app.renderNextFrame = true;
            },
            theme() {
                app.scene.gammaCorrection = manifest.scene.gamma;
                app.scene.toneMapping = manifest.scene.tone;
                app.scene.exposure = manifest.scene.exposure;
                const ambient = manifest.scene.ambient;
                app.scene.ambientLight.set(ambient.r, ambient.g, ambient.b);
                app.renderNextFrame = true;
            }
        };
    }
};
