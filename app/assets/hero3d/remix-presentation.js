// Live, draggable 3D car for the LynkKey H5 mockup. Sits on top of the cockpit demo scene
// (cockpit-vehicle.js, loaded after this file) and exposes window.Car.
(function(){
 const host=document.querySelector('#viewport'), Q=new URLSearchParams(location.search);
 const TG=(Q.get('t')||'0,0,0').split(',').map(Number);   // debug: look-at offset
 const ZOOM=+(Q.get('zoom')||.9);   // <1 = car larger in the stage
 const FOV=24, WIN_POS=[0,.16,1], AMBER=[1,.52,.04], WHITE=[.91,.96,1], RED=[1,.05,.03], HOT=(Q.get('hc')||'1,.42,.1').split(',').map(Number);
 const st={locked:true,win:0,trunk:0,dark:true,engine:false};   // win 2 = fully open, sunroof included
 const view={a:+(Q.get('a')||38),e:+(Q.get('e')||9),ta:0,te:0,z:1,tz:1}; view.ta=view.a; view.te=view.e;
 const tracks={};                       // key -> {pos,to,speed,apply}
 const light={head:0,headTo:0,blink:0,blinkTo:0,brake:0};
 let S,pc,app,cam,car,seq=0,ready=false,pendingPaint=Q.get('paint');
 let intro=false,idle=0,clock=0,base,baseR,drive=null,driveIn=()=>{},cine=null,cinema=()=>{};
 const sleep=ms=>new Promise(r=>setTimeout(r,ms));
 const wake=()=>{if(app)app.renderNextFrame=true;};
 const meshesOf=e=>[...e.findComponents('render'),...e.findComponents('model')].flatMap(c=>c.meshInstances);
 function track(key,to,speed,apply){const t=tracks[key]||(tracks[key]={pos:to,apply});t.to=to;t.speed=speed;if(apply)t.apply=apply;wake();}
 function jump(){for(const t of Object.values(tracks)){t.pos=t.to;t.apply(t.pos);}light.head=light.headTo;light.blink=light.blinkTo=0;wake();}

 // ---- public API ----
 function applyParts(){
  if(!ready)return;
  track('win',WIN_POS[st.win],.75); track('mirror',st.locked&&!drive?1:0,1.1);
  S.setRoof(st.win===2?1:0); if(S.states.trunk!==!!st.trunk)S.control('trunk',!!st.trunk);
  if(applyParts.dark!==st.dark){applyParts.dark=st.dark;S.setTheme(st.dark?'dark':'light');}
  wake();
 }
 // Lamps are on while the car is unlocked or the engine runs (remote start keeps the doors locked).
 const lit=()=>(!st.locked||st.engine)?1:0;
 async function blink(n,my){for(let i=0;i<n;i++){if(my!==seq)return false;light.blinkTo=1;wake();await sleep(330);light.blinkTo=0;wake();await sleep(330);}return my===seq;}
 window.Car={
  get ready(){return ready;}, get state(){return Object.assign({},st);},
  paintModel(on){if(S&&S.setPaintModel)S.setPaintModel(on);},
  // Sets states without any light show (initial sync, windows, sunroof, tailgate, theme).
  set(o,instant){const was=lit();Object.assign(st,o);if(lit()!==was)light.headTo=lit();applyParts();if(instant&&ready)jump();},
  // Unlock: indicators flash once, mirrors unfold, then the headlights come up slowly.
  async unlock(){const my=++seq;st.locked=false;applyParts();light.headTo=0;if(await blink(1,my)){light.headTo=1;wake();}},
  // Lock: indicators flash twice, lights go out, mirrors fold.
  async lock(){const my=++seq;st.locked=true;applyParts();light.headTo=0;if(await blink(2,my)&&lit()){light.headTo=1;wake();}},
  // Find: random 2-3 s wait, hazards twice, 1 s pause, twice again.
  async find(){const my=++seq;await sleep(2000+Math.random()*1000);if(!await blink(2,my))return;await sleep(670);await blink(2,my);},
  paints:[], paint(name){const b=[...document.querySelectorAll('.paint')].find(x=>x.getAttribute('aria-label')===name);if(b){b.click();wake();}else pendingPaint=name;},
  view(a,e,instant){view.ta=a;view.te=e;if(instant){view.a=a;view.e=e;}wake();},
  driveIn(){driveIn();},
  // opening move chosen in the app: 'drive' = drives in and brakes, 'orbit' = the camera settles from higher and wider
  intro(mode){if(!ready)return;if(mode==='orbit'){view.a=view.ta+26;view.e=Math.min(84,view.te+17);intro=true;wake();}else if(mode==='cinema')cinema();else driveIn();},
  debug:{light,tracks,jump:()=>jump()}
 };

 addEventListener('car-ready',()=>{try{
  S=window.CarScene; pc=window.pc; app=S.app; cam=S.camera; car=S.car;
  cam.camera.fov=FOV;
  // The demo's own orbit handlers are replaced: full 360 degrees, never below the floor.
  host.onpointerdown=host.onpointermove=host.onpointerup=host.onpointercancel=host.onlostpointercapture=null;
  let drag=null;
  host.addEventListener('pointerdown',e=>{if(drag)return;intro=false;try{host.setPointerCapture(e.pointerId);}catch(_){}drag={id:e.pointerId,x:e.clientX,y:e.clientY,a:view.ta,e:view.te};});
  host.addEventListener('pointermove',e=>{if(!drag||drag.id!==e.pointerId)return;view.ta=drag.a-(e.clientX-drag.x)*.45;view.te=Math.max(2,Math.min(84,drag.e+(e.clientY-drag.y)*.32));wake();});
  const up=e=>{if(drag&&drag.id===e.pointerId)drag=null;};
  host.addEventListener('pointerup',up);host.addEventListener('pointercancel',up);
  host.addEventListener('wheel',e=>e.stopImmediatePropagation(),{capture:true,passive:true});   // no zoom

  // Ground shadow: a soft footprint under the car so it reads as parked.
  const old=app.root.findByName('Contact shadow'); if(old)old.enabled=false;
  const cv=document.createElement('canvas');cv.width=cv.height=256;const g=cv.getContext('2d');
  g.filter='blur(16px)';g.fillStyle='rgba(0,0,0,.95)';g.beginPath();g.roundRect(64,34,128,188,34);g.fill();
  g.filter='blur(30px)';g.fillStyle='rgba(0,0,0,.5)';g.beginPath();g.roundRect(50,22,156,212,40);g.fill();
  const tex=new pc.Texture(app.graphicsDevice,{mipmaps:false});tex.setSource(cv);
  const sm=new pc.StandardMaterial();sm.useLighting=false;sm.diffuse=new pc.Color(0,0,0);sm.opacityMap=tex;sm.opacityMapChannel='a';sm.blendType=pc.BLEND_NORMAL;sm.depthWrite=false;sm.update();
  const sh=new pc.Entity('Parked shadow');sh.addComponent('render',{type:'plane',material:sm,castShadows:false,receiveShadows:false});
  sh.setLocalScale(S.size.x*1.85,1,S.size.z*1.33);sh.setPosition(0,.004,0);app.root.addChild(sh);

  base=car.getLocalPosition().clone();baseR=car.getLocalEulerAngles().clone();
  // Lamps. Front: the two slanted bars (FLight01) are DRL and indicator; the lower block holds the projector
  // headlamps (FLight02); the long thin tail along the fender is black trim and stays dark. Rear: BLight01 = tail (red), BLight03 = indicator.
  const LATE=()=>-2e4,dk=()=>st.dark?1:cine?cine.n:0;   // LATE: drawn after the intro veil, so lamps stay bright on a darkened body
  const groups={head:[],pick:[],tail:[],ind:[],mirror:[],tglass:[],stop:[]},glows={head:[],pick:[],tail:[],ind:[],mirror:[],tglass:[],stop:[]};
  const byNode={};for(const m of meshesOf(car))byNode[m.node.name]=m;
  for(const m of meshesOf(car)){const n=m.material.name;
   const k=n==='FLight02'?'head':n==='FLight01'?'pick':n==='BLight01'||(n==='Chrome01_WE_Light'&&/^Trunk_/.test(m.node.name))?'tail':n==='BLight03'?'ind':n==='Light_01'?'mirror':null;
   if(!k)continue;m.material=m.material.clone();groups[k].push(m.material);}
  // Lens covers. The model ships them as a 62 % grey (front) / 50 % dark red (rear) film, which greys out whatever is lit behind them.
  // Front: clear dark-tinted glass. Rear: the red lens itself glows with the tail lamps.
  // Both become glossy glass that mirrors the surroundings like the windows do, over a black housing, so an unlit lamp reads as dark glass instead of grey.
  const win=meshesOf(car).find(m=>m.material.name==='Glass_WW'),G=k=>+(Q.get(k)||{fg:.22,bg:.22,bd:.06,hs:.05,rh:.26,lr:.14}[k]);
  function glassy(mat,r,g,b,op){mat.diffuse=new pc.Color(r,g,b);mat.opacity=op;mat.blendType=pc.BLEND_NORMAL;mat.depthWrite=false;mat.opacityFadesSpecular=false;
   mat.useMetalness=false;mat.specular=new pc.Color(.9,.9,.9);mat.gloss=96;mat.shininess=96;
   if(win){const w=win.material;mat.cubeMap=w.cubeMap;mat.sphereMap=w.sphereMap;mat.reflectivity=(w.reflectivity||1)*G('lr');}mat.update();}
  const housing=new Set(),rearHousing=[];   // front lamps sit in a black housing, the tail lamp's inside is silver-grey
  for(const m of meshesOf(car)){const n=m.material.name;
   if(n==='Plastic01_BK_Light'||n==='Piano01_BK_Light'){if(m.aabb.center.z<0){m.material=m.material.clone();rearHousing.push(m.material);}else housing.add(m.material);continue;}
   if(n!=='FLightGlass'&&n!=='BLightGlass')continue;m.material=m.material.clone();
   if(n==='FLightGlass')glassy(m.material,.02,.02,.025,G('fg'));
   else{glassy(m.material,G('bd'),.02,.02,G('bg'));(m.node.name!=='Trunk_EXT_2'?groups.tglass:groups.stop).push(m.material);}}   // Trunk_EXT_2 = high-mount stop lamp, dark unless braking
  for(const mat of housing){mat.diffuse=new pc.Color(G('hs'),G('hs'),G('hs'));mat.update();}
  for(const mat of rearHousing){mat.diffuse=new pc.Color(G('rh'),G('rh'),G('rh')*1.03);mat.update();}
  // Unlit, as on the real car: clear glass over silver light guides and chrome letters, with only the top strip red.
  for(const mat of groups.ind)mat.diffuse=new pc.Color(.72,.72,.75);
  for(const mat of groups.tail)mat.diffuse=Math.abs(mat.diffuse.r-mat.diffuse.g)<.05?new pc.Color(.8,.8,.82):new pc.Color(.62,.05,.07);
  // world-space vertices of a mesh
  function verts(m){const P=[];m.mesh.getPositions(P);const w=m.node.getWorldTransform(),v=new pc.Vec3(),o=new pc.Vec3(),W=new Float32Array(P.length);
   for(let i=0;i<P.length;i+=3){v.set(P[i],P[i+1],P[i+2]);w.transformPoint(v,o);W[i]=o.x;W[i+1]=o.y;W[i+2]=o.z;}return {P,W};}
  // bounds of one side (sx=1 left, -1 right) of a mesh that spans both sides
  function sideBox(m,sx){const {W}=verts(m),mn=[9,9,9],mx=[-9,-9,-9];for(let i=0;i<W.length;i+=3){if(W[i]*sx<=0)continue;for(let j=0;j<3;j++){mn[j]=Math.min(mn[j],W[i+j]);mx[j]=Math.max(mx[j],W[i+j]);}}return {mn,mx,c:mn.map((v,j)=>(v+mx[j])/2)};}
  // Emissive copy of the part of a mesh whose triangles pass keep(cx,cy,cz): lights exactly that surface.
  function overlay(k,m,keep,gain){const {P,W}=verts(m),I=[],O=[];m.mesh.getIndices(I);
   for(let i=0;i<I.length;i+=3){const a=I[i]*3,b=I[i+1]*3,c=I[i+2]*3;if(keep((W[a]+W[b]+W[c])/3,(W[a+1]+W[b+1]+W[c+1])/3,(W[a+2]+W[b+2]+W[c+2])/3))O.push(I[i],I[i+1],I[i+2]);}
   if(!O.length)return;const mesh=new pc.Mesh(app.graphicsDevice);mesh.setPositions(P);mesh.setIndices(O);mesh.update();
   const mat=new pc.StandardMaterial();mat.useLighting=false;mat.useFog=false;mat.diffuse=new pc.Color(0,0,0);mat.cull=pc.CULLFACE_NONE;mat.depthBias=-2;mat.slopeDepthBias=-2;mat.blendType=pc.BLEND_ADDITIVE;mat.depthWrite=false;mat.update();
   const omi=new pc.MeshInstance(mesh,mat);omi.calculateSortDistance=LATE;const e=new pc.Entity('lamp overlay '+k);m.node.addChild(e);e.addComponent('render',{meshInstances:[omi],castShadows:false,receiveShadows:false});e.enabled=false;
   glows[k].push({e,m:mat,gain,flat:true});}
  if(byNode.EXT_17)overlay('pick',byNode.EXT_17,()=>true,+(Q.get('pg')||1.5));   // the two slanted bars light up as a whole
  const last={};
  function lamp(k,c,i){const key=c.map(v=>v.toFixed(2))+'|'+i.toFixed(2)+'|'+dk().toFixed(2);if(last[k]===key)return;last[k]=key;
   for(const mat of groups[k]){mat.emissive=new pc.Color(c[0],c[1],c[2]);mat.emissiveIntensity=Math.max(.01,i);mat.update();}
   for(const gl of glows[k]){gl.e.enabled=i>.03;gl.m.emissive=new pc.Color(c[0],c[1],c[2]);const env=gl.flat?1:.35+.65*dk();gl.m.emissiveIntensity=i*gl.gain*env;gl.m.update();
    if(!gl.flat){const sz=gl.size*(1+(gl.night-1)*dk())*(.6+.4*Math.min(1,i/2));gl.e.setLocalScale(sz,1,sz);}}}
  const mix=(a,b,t)=>a.map((v,i)=>v+(b[i]-v)*t);
  function lamps(){const h=light.head,b=light.blink;
   lamp('head',WHITE,h*2.4);
   lamp('pick',b>.5?AMBER:WHITE,b>.5?b*3:h*2.2*(1-b*2));      // never a white/amber blend: DRL goes out, amber comes on
   {const v=G('rh')*(1-.8*Math.min(1,h));if(lamps.rh!==v){lamps.rh=v;for(const mat of rearHousing){mat.diffuse=new pc.Color(v,v,v*1.03);mat.update();}}}   // lit, the inside of the tail lamp falls dark behind the glow
   const br=light.brake;   // braking: tail lamps brighter, the red lens itself glows and the high-mount stop lamp comes on
   lamp('tail',RED,Math.max(h*+(Q.get('tl')||5),br*8));lamp('tglass',RED,Math.max(h*+(Q.get('tg')||.15),br*.9));lamp('stop',RED,br*2.5);
   lamp('ind',b>.5?AMBER:HOT,b>.5?b*3.5:h*+(Q.get('il')||5)*(1-b*2));   // the segment blocks are the hottest part of the tail lamp and read orange
   lamp('mirror',AMBER,b*3.5);}
  const beam=car.findByName('Headlight ground beams');
  // Glow sprites: small additive camera-facing discs placed from the lamp meshes' own bounds.
  const gcv=document.createElement('canvas');gcv.width=gcv.height=128;const gx=gcv.getContext('2d'),rg=gx.createRadialGradient(64,64,0,64,64,64);
  gx.fillStyle='#000';gx.fillRect(0,0,128,128);rg.addColorStop(0,'rgb(150,150,150)');rg.addColorStop(.2,'rgb(70,70,70)');rg.addColorStop(.5,'rgb(18,18,18)');rg.addColorStop(1,'rgb(0,0,0)');gx.fillStyle=rg;gx.fillRect(0,0,128,128);
  const gtex=new pc.Texture(app.graphicsDevice,{mipmaps:false});gtex.setSource(gcv);
  function glow(k,x,y,z,size,gain,night,tex,list){const m=new pc.StandardMaterial();m.useLighting=false;m.useFog=false;m.useTonemap=false;m.diffuse=new pc.Color(0,0,0);m.emissiveMap=tex||gtex;if(tex)m.depthTest=false;m.blendType=pc.BLEND_ADDITIVE;m.depthWrite=false;m.alphaWrite=false;m.cull=pc.CULLFACE_NONE;m.update();
   const e=new pc.Entity('glow '+k);e.addComponent('render',{type:'plane',material:m,castShadows:false,receiveShadows:false});e.setLocalScale(size,1,size);for(const mi of e.render.meshInstances)mi.calculateSortDistance=LATE;car.addChild(e);e.setPosition(x,y,z);e.enabled=false;const r={e,m,gain,size,night:night||1,p:new pc.Vec3(x,y,z)};(list||glows[k]).push(r);return r;}
  const GS=+(Q.get('gs')||1);
  // Lens flare for looking into a headlamp: a wide horizontal streak plus a few thin rays.
  const fcv=document.createElement('canvas');fcv.width=fcv.height=256;const fx=fcv.getContext('2d');fx.fillStyle='#000';fx.fillRect(0,0,256,256);fx.globalCompositeOperation='lighter';
  function ray(deg,len,thick,a){fx.save();fx.translate(128,128);fx.rotate(deg*Math.PI/180);fx.scale(len,thick);const g=fx.createRadialGradient(0,0,0,0,0,1);
   g.addColorStop(0,`rgba(255,255,255,${a})`);g.addColorStop(.25,`rgba(255,255,255,${a*.35})`);g.addColorStop(1,'rgba(255,255,255,0)');fx.fillStyle=g;fx.beginPath();fx.arc(0,0,1,0,7);fx.fill();fx.restore();}
  ray(0,126,5,.9);ray(0,70,12,.35);ray(90,56,3,.5);ray(34,62,2.2,.4);ray(-34,62,2.2,.4);ray(63,40,1.8,.3);ray(-63,40,1.8,.3);ray(0,34,34,.3);
  const ftex=new pc.Texture(app.graphicsDevice,{mipmaps:false});ftex.setSource(fcv);const flares=[];
  const beamMat=beam&&meshesOf(beam)[0]&&meshesOf(beam)[0].material,camDir=new pc.Vec3();if(beam)for(const mi of meshesOf(beam))mi.calculateSortDistance=LATE;
  // Headlamp light that depends on where you look from: halo and flare grow as the camera comes round to face the lamp; beams fade in on the ground.
  function flare(){const h=light.head,D=dk(),env=.35+.65*D,cp=cam.getPosition();
   for(const gl of glows.head){if(!gl.f)continue;camDir.sub2(cp,gl.e.getPosition()).normalize();const face=camDir.dot(gl.f),t=Math.min(1,Math.max(0,(face-.55)/.4)),f=t*t*(3-2*t);
    const sz=gl.size*(1+(gl.night-1)*D)*(.6+.4*h)*(1+1.6*f);gl.e.setLocalScale(sz,1,sz);gl.m.emissiveIntensity=h*2.4*gl.gain*env*(1+.8*f);gl.m.update();
    const on=h>.03&&f>.01;gl.fl.e.enabled=on;if(on){const fs=gl.fl.size*(.45+.55*f)*(.7+.3*D);gl.fl.e.setLocalScale(fs,1,fs);gl.fl.m.emissive=new pc.Color(WHITE[0],WHITE[1],WHITE[2]);gl.fl.m.emissiveIntensity=h*f*(.6+.9*D);gl.fl.m.update();}}
   if(beam){beam.enabled=h>.02;if(beamMat&&beam.enabled){beamMat.opacity=h*(.45+.55*D);beamMat.update();}}}
  for(const sx of [1,-1]){
   if(byNode.EXT_29){const b=sideBox(byNode.EXT_29,sx);const g=glow('head',b.c[0],b.c[1],b.mx[2]+.02,.2*GS,.9,3);g.f=new pc.Vec3(sx*.1,.02,1).normalize();g.fl=glow('flare',b.c[0],b.c[1],b.mx[2]+.02,1.5*GS,1,1,ftex,flares);}
   glow('mirror',sx*.87,.96,.45,.1*GS,.6);}

  // Window glass: squashed down onto the belt line (same approach as the app's hero.js).
  const glass=[];
  for(const code of ['LFDoor','RFDoor','LBDoor','RBDoor']){const part=car.children.find(p=>p.name.includes('_'+code+'.'));if(!part)continue;
   for(const m of meshesOf(part)){if(!/^Glass_WW$/.test(m.material.name))continue;
    const inv=m.node.parent.getWorldTransform().clone().invert(),down=inv.transformVector(new pc.Vec3(0,-1,0));
    const ax=['x','y','z'].reduce((a,b)=>Math.abs(down[a])>=Math.abs(down[b])?a:b);
    glass.push({m,node:m.node,o:m.node.getLocalPosition().clone(),sc:m.node.getLocalScale().clone(),down,ax,drop:m.node.getPosition().y-(m.aabb.center.y-m.aabb.halfExtents.y)});}}
  tracks.win={pos:0,to:0,speed:.75,apply(pos){for(const w of glass){const k=w.drop*pos,sc=w.sc.clone();sc[w.ax]*=Math.max(.001,1-pos);
   w.node.setLocalScale(sc);w.node.setLocalPosition(w.o.x+w.down.x*k,w.o.y+w.down.y*k,w.o.z+w.down.z*k);w.m.visible=pos<1;}}};

  // Door mirrors: the small meshes sticking out of each front door, folded around a vertical hinge at their inner edge.
  // Plastic01_BK_EXT (LFDoor_EXT_9 / RFDoor_EXT_10) merges the lower door cladding, fixed mirror base and moving mirror bezel/housing,
  // so split out its moving mirror-head triangle components rather than filtering only by whole-mesh aabb.
  const isMirrorBox=b=>Math.abs(b.center.x)>.74&&b.halfExtents.y<.1&&b.center.y>.85;
  function splitMirror(m){
   const I=[],P=[];if(!m.mesh.vertexBuffer||!m.mesh.getIndices(I)||!I.length||!m.mesh.getPositions(P))return null;
   const elems=m.mesh.vertexBuffer.getFormat().elements.map(el=>{const arr=[];m.mesh.getVertexStream(el.name,arr);return {el,arr};});
   const {W}=verts(m),nt=I.length/3,par=new Int32Array(nt),vtri=new Map();
   for(let t=0;t<nt;t++)par[t]=t;
   const find=x=>{while(par[x]!==x)x=par[x]=par[par[x]];return x;};
   const unite=(a,b)=>{a=find(a);b=find(b);if(a!==b)par[b]=a;};
   for(let t=0;t<nt;t++)for(let k=0;k<3;k++){const v=I[t*3+k]*3;
    const key=Math.round(P[v]*1e3)+','+Math.round(P[v+1]*1e3)+','+Math.round(P[v+2]*1e3);
    const prev=vtri.get(key);if(prev!==undefined)unite(prev,t);else vtri.set(key,t);}
   const boxes=new Map();
   for(let t=0;t<nt;t++){const r=find(t);let b=boxes.get(r);if(!b){b={mn:[9,9,9],mx:[-9,-9,-9]};boxes.set(r,b);}
    for(let k=0;k<3;k++){const v=I[t*3+k]*3;for(let j=0;j<3;j++){b.mn[j]=Math.min(b.mn[j],W[v+j]);b.mx[j]=Math.max(b.mx[j],W[v+j]);}}}
   const moveComp=new Set();
   for(const [r,b] of boxes){const cx=(b.mn[0]+b.mx[0])/2,cy=(b.mn[1]+b.mx[1])/2,hy=(b.mx[1]-b.mn[1])/2;
    // head pieces, plus the small foot cup next to it (open on top, the head hides it only while unfolded)
    if(isMirrorBox({center:{x:cx,y:cy},halfExtents:{y:hy}})||(Math.abs(cx)>.68&&cy>.85&&hy<.08))moveComp.add(r);}
   if(!moveComp.size)return null;
   const stayIdx=[],moveIdx=[];
   for(let t=0;t<nt;t++)(moveComp.has(find(t))?moveIdx:stayIdx).push(I[t*3],I[t*3+1],I[t*3+2]);
   if(!stayIdx.length)return null;
   const compact=idx=>{const map=new Map(),oI=[],outs=elems.map(()=>[]);
    for(const vi of idx){let ni=map.get(vi);if(ni===undefined){ni=map.size;map.set(vi,ni);
     for(let s=0;s<elems.length;s++){const k=elems[s].el.numComponents,a=elems[s].arr,o=outs[s];for(let j=0;j<k;j++)o.push(a[vi*k+j]);}}
     oI.push(ni);}
    const mesh=new pc.Mesh(app.graphicsDevice);
    for(let s=0;s<elems.length;s++){const {name,numComponents,dataType,normalize,asInt}=elems[s].el;
     mesh.setVertexStream(name,outs[s],numComponents,undefined,dataType,normalize,asInt);}
    mesh.setIndices(oI);mesh.update();return mesh;};
   m.mesh=compact(stayIdx);
   // the fixed mirror foot is an open cup the head normally covers; once folded you look into it, so draw both faces
   {const mat=m.material.clone();mat.cull=pc.CULLFACE_NONE;mat.update();m.material=mat;}
   const e=new pc.Entity(m.node.name+' mirror');m.node.parent.addChild(e);
   e.setLocalPosition(m.node.getLocalPosition());e.setLocalRotation(m.node.getLocalRotation());e.setLocalScale(m.node.getLocalScale());
   const mi=new pc.MeshInstance(compact(moveIdx),m.material);
   e.addComponent('render',{meshInstances:[mi],castShadows:false,receiveShadows:false});
   return e.render.meshInstances[0];
  }
  const hinges=[];
  for(const code of ['LFDoor','RFDoor']){const part=car.children.find(p=>p.name.includes('_'+code+'.'));if(!part)continue;
   const ms=[];
   for(const m of meshesOf(part)){
    if(isMirrorBox(m.aabb)){ms.push(m);continue;}
    if(Math.abs(m.aabb.center.x)+m.aabb.halfExtents.x>.77&&m.aabb.center.y+m.aabb.halfExtents.y>.85){const sm=splitMirror(m);if(sm)ms.push(sm);}
   }
   if(!ms.length)continue;
   let box=ms[0].aabb.clone();ms.forEach(m=>box.add(m.aabb));const side=box.center.x>0?1:-1;
   const parent=ms[0].node.parent,inv=parent.getWorldTransform().clone().invert();
   const lp=inv.transformPoint(new pc.Vec3(box.center.x-side*box.halfExtents.x,box.center.y,box.center.z));
   const axis=inv.transformVector(new pc.Vec3(0,1,0)).normalize();
   const h=new pc.Entity('mirror hinge '+code);parent.addChild(h);h.setLocalPosition(lp);
   for(const node of new Set(ms.map(m=>m.node))){if(node.parent!==parent)continue;const p=node.getLocalPosition().clone();node.reparent(h);node.setLocalPosition(p.x-lp.x,p.y-lp.y,p.z-lp.z);}
   const gl=glows.mirror.find(g=>g.p.x*side>0);let gp=null;
   if(gl){gp=new pc.Entity('mirror glow '+code);h.addChild(gp);gp.setPosition(gl.p);}
   hinges.push({h,axis,side,gl,gp});}
  const FOLD=+(Q.get('fold')||62);
  tracks.mirror={pos:1,to:1,speed:1.1,apply(pos){for(const m of hinges){m.h.setLocalRotation(new pc.Quat().setFromAxisAngle(m.axis,m.side*FOLD*pos));if(m.gl&&m.gp)m.gl.e.setPosition(m.gp.getPosition());}}};

  // ---- Opening move: the car drives into the frame and brakes to a stop ----
  // Each axle carries both wheels on one line, so the rims, tyres and discs of a part turn around that axle (calipers stay put).
  const spin=[];
  for(const code of ['FTires','BTires']){const part=car.children.find(p=>p.name.includes('_'+code+'.'));if(!part)continue;
   const ms=meshesOf(part).filter(m=>m.visible);if(!ms.length)continue;
   let box=ms[0].aabb.clone();ms.forEach(m=>box.add(m.aabb));const R0=box.halfExtents.y;
   const byParent=new Map();for(const m of ms){if(/^BrakeC/.test(m.material.name))continue;const p=m.node.parent;if(!byParent.has(p))byParent.set(p,new Set());byParent.get(p).add(m.node);}
   const pivots=[];
   for(const [parent,nodes] of byParent){const inv=parent.getWorldTransform().clone().invert(),lp=inv.transformPoint(box.center),axis=inv.transformVector(new pc.Vec3(1,0,0)).normalize();
    const pv=new pc.GraphNode(code+' axle');parent.addChild(pv);pv.setLocalPosition(lp);
    for(const node of nodes){const p=node.getLocalPosition().clone();node.reparent(pv);node.setLocalPosition(p.x-lp.x,p.y-lp.y,p.z-lp.z);}
    pivots.push({pv,axis});}
   spin.push({part,o:part.getLocalPosition().clone(),r:R0,pivots,ang:0});}
  const shadowAt=()=>{const p=car.getLocalPosition();sh.setPosition(p.x-base.x,.004,p.z-base.z);};
  const DIVE=+(Q.get('dive')||.28);   // degrees of nose dive per m/s^2 of braking
  driveIn=(o={})=>{
   const D=o.D||+(Q.get('dd')||12),t1=o.t1||+(Q.get('dc')||.45),T2=o.T2||+(Q.get('db')||1.55),v0=D/(t1+T2/2);
   drive={t:0,D,t1,T2,v0,dec:v0/T2,pitch:0,pv:0,x:0,v:v0,stopT:0};
   intro=false;tracks.mirror.pos=tracks.mirror.to=0;tracks.mirror.apply(0);light.head=light.headTo=1;wake();};
  function driveStep(dt){const d=drive;d.t+=dt;let a=0;
   if(d.t<d.t1){d.v=d.v0;d.x=d.v0*d.t;}
   else if(d.t<d.t1+d.T2){const u=d.t-d.t1;d.v=d.v0-d.dec*u;d.x=d.v0*d.t1+d.v0*u-.5*d.dec*u*u;a=d.dec;}
   else{d.v=0;d.x=d.D;d.stopT+=dt;}
   light.brake=a>0?1:Math.max(0,1-d.stopT/.9);light.head=light.headTo=1;
   // body pitch: a damped spring pulled forward while braking, released (rebound) once stopped
   const target=a*DIVE;d.pv+=(70*(target-d.pitch)-8.5*d.pv)*dt;d.pitch+=d.pv*dt;
   car.setLocalPosition(base.x,base.y,base.z-(d.D-d.x));car.setLocalEulerAngles(baseR.x+d.pitch,baseR.y,baseR.z);
   // keep the wheels on the ground: undo the body pitch for the two tyre parts
   const qi=new pc.Quat().setFromEulerAngles(-d.pitch,0,0);
   for(const w of spin){w.part.setLocalRotation(qi);w.part.setLocalPosition(qi.transformVector(w.o,new pc.Vec3()));
    w.ang+=d.v*dt/w.r*180/Math.PI;for(const p of w.pivots)p.pv.setLocalRotation(new pc.Quat().setFromAxisAngle(p.axis,w.ang));}
   shadowAt();
   if(d.stopT>.5&&Math.abs(d.pitch)<.01&&Math.abs(d.pv)<.05){   // settled: park and show the car's real state
    car.setLocalPosition(base);car.setLocalEulerAngles(baseR);for(const w of spin){w.part.setLocalRotation(pc.Quat.IDENTITY);w.part.setLocalPosition(w.o);}
    shadowAt();drive=null;light.brake=0;light.headTo=lit();applyParts();}}

  // 光影入场 (cinema): the car comes out of the dark from further away, headlamps first, and the body lights up as it arrives.
  // A black veil behind the far plane is drawn only where the car already wrote depth (FUNC_GREATER), so it darkens the body
  // and leaves the transparent background alone; lamp glows, flares and ground beams sort after it and stay bright.
  // #curtain in car.html is a soft dark backdrop behind the canvas, so the same scene works on the light theme.
  const veilM=new pc.StandardMaterial();veilM.useLighting=false;veilM.useSkybox=false;veilM.useFog=false;veilM.useTonemap=false;veilM.diffuse=new pc.Color(0,0,0);veilM.emissive=new pc.Color(0,0,0);
  veilM.opacity=0;veilM.blendType=pc.BLEND_NORMAL;veilM.depthWrite=false;veilM.depthFunc=pc.FUNC_GREATER;veilM.alphaWrite=false;veilM.cull=pc.CULLFACE_NONE;veilM.update();
  const veil=new pc.Entity('intro veil');veil.addComponent('render',{type:'plane',material:veilM,castShadows:false,receiveShadows:false});
  for(const mi of veil.render.meshInstances)mi.calculateSortDistance=()=>-1e4;
  cam.addChild(veil);veil.setLocalPosition(0,0,-90);veil.setLocalEulerAngles(90,0,0);veil.setLocalScale(600,1,600);veil.enabled=false;
  const curtain=document.getElementById('curtain');
  const ss=(a,b,x)=>{const t=Math.min(1,Math.max(0,(x-a)/(b-a)));return t*t*(3-2*t);};
  cinema=()=>{const t1=+(Q.get('ct1')||.9),T2=+(Q.get('ct2')||1.8);driveIn({D:+(Q.get('cd')||11),t1,T2});cine={t:0,T:t1+T2,n:1};veil.enabled=true;cineStep(0);};
  function cineStep(dt){const c=cine;c.t+=dt;const t=c.t,T=c.T;
   // stays a silhouette while it rolls in, lights up as it brakes
   const reveal=.03+.97*Math.pow(ss(.5*T,T+.4,t),1.4);veilM.opacity=1-reveal;veilM.update();
   c.n=1-ss(T+.1,T+.8,t);if(curtain)curtain.style.opacity=c.n.toFixed(3);
   if(drive)light.head=light.headTo=ss(.08,.55,t);   // lamps come on first, out of the dark
   if(t>T+.85){cine=null;veil.enabled=false;if(curtain)curtain.style.opacity='0';}}

  Car.paints=[...document.querySelectorAll('.paint')].map(b=>({name:b.getAttribute('aria-label'),color:b.style.background}));
  if(pendingPaint)Car.paint(pendingPaint);

  // Registered after the demo's own handlers, so this camera pose always wins.
  app.on('update',dt=>{
   dt=Math.min(dt,.05);let busy=false;
   if(drive&&!drive.frozen){driveStep(dt);busy=true;}
   if(cine&&!cine.frozen){cineStep(dt);busy=true;}
   const k=1-Math.exp(-(intro?3.2:14)*dt);
   // Engine running: a barely visible idle tremble of the whole car.
   if(!drive&&(st.engine||idle>0)){idle=Math.min(1,Math.max(0,idle+(st.engine?dt/.6:-dt/.4)));clock+=dt;
    const y=(Math.sin(clock*81)*.6+Math.sin(clock*53+1)*.4)*.0012*idle,r=Math.sin(clock*67+.5)*.02*idle;
    car.setLocalPosition(base.x,base.y+y,base.z);car.setLocalEulerAngles(baseR.x,baseR.y,baseR.z+r);busy=true;}
   for(const [c,t] of [['a','ta'],['e','te'],['z','tz']]){const d=view[t]-view[c];if(Math.abs(d)>.002){view[c]+=d*k;busy=true;}else view[c]=view[t];}
   if(intro&&view.a===view.ta&&view.e===view.te)intro=false;
   const cvs=app.graphicsDevice.canvas,asp=cvs.width/Math.max(1,cvs.height),vf=FOV*Math.PI/360,hf=Math.atan(Math.tan(vf)*asp);
   const R=Math.hypot(S.size.x,S.size.z)/2,dist=Math.max(R/Math.sin(hf),S.size.y*.95/Math.sin(vf))*(ZOOM+.13*Math.sin(view.e*Math.PI/180)**2)*view.z;
   const a=view.a*Math.PI/180,p=view.e*Math.PI/180,ly=S.size.y*.42,hz=dist*Math.cos(p);
   // while it drives in, the camera turns part of the way toward the car: far off-axis, perspective stretches it
   let fx=0,fz=0;if(drive){const cp=car.getLocalPosition(),w=+(Q.get('fw')||.55);fx=(cp.x-base.x)*w;fz=(cp.z-base.z)*w;}
   cam.setPosition(TG[0]+Math.sin(a)*hz,TG[1]+ly+dist*Math.sin(p),TG[2]+Math.cos(a)*hz);cam.lookAt(TG[0]+fx,TG[1]+ly,TG[2]+fz);
   for(const t of Object.values(tracks)){if(t.pos===t.to)continue;const step=t.speed*dt;t.pos=Math.abs(t.to-t.pos)<=step?t.to:t.pos+Math.sign(t.to-t.pos)*step;t.apply(t.pos);busy=true;}
   if(light.head!==light.headTo){const step=dt/(light.headTo>light.head?1.9:.45);light.head=Math.abs(light.headTo-light.head)<=step?light.headTo:light.head+Math.sign(light.headTo-light.head)*step;busy=true;}
   if(light.blink!==light.blinkTo){const step=dt/.07;light.blink=Math.abs(light.blinkTo-light.blink)<=step?light.blinkTo:light.blink+Math.sign(light.blinkTo-light.blink)*step;busy=true;}
   lamps(); flare();
   const cpos=cam.getPosition();for(const k in glows)for(const gl of glows[k])if(gl.e.enabled&&!gl.flat){gl.e.lookAt(cpos);gl.e.rotateLocal(-90,0,0);}
   for(const gl of flares)if(gl.e.enabled){gl.e.lookAt(cpos);gl.e.rotateLocal(-90,0,0);}
   if(busy)app.renderNextFrame=true;
  });

  if(Q.get('z'))view.z=view.tz=+Q.get('z');
  if(Q.get('hide'))for(const m of meshesOf(car))if(Q.get('hide').split(',').includes(m.node.name))m.visible=false;
  if(Q.get('hl')){const rows=[];for(const pair of Q.get('hl').split(',')){const [nm,hex]=pair.split(':');for(const m of meshesOf(car)){if(m.node.name!==nm)continue;
     const mat=new pc.StandardMaterial();mat.useLighting=false;mat.emissive=new pc.Color(parseInt(hex.slice(0,2),16)/255,parseInt(hex.slice(2,4),16)/255,parseInt(hex.slice(4,6),16)/255);mat.cull=pc.CULLFACE_NONE;mat.update();m.material=mat;
     const P=[];m.mesh.getPositions(P);const w=m.node.getWorldTransform(),v=new pc.Vec3(),o=new pc.Vec3();const bb={L:null,R:null};
     for(let i=0;i<P.length;i+=3){v.set(P[i],P[i+1],P[i+2]);w.transformPoint(v,o);const k=o.x>0?'L':'R';const b=bb[k]||(bb[k]={mn:[9,9,9],mx:[-9,-9,-9],n:0});b.n++;['x','y','z'].forEach((c,j)=>{b.mn[j]=Math.min(b.mn[j],o[c]);b.mx[j]=Math.max(b.mx[j],o[c]);});}
     rows.push(nm+' '+JSON.stringify(bb,(k,x)=>typeof x==='number'?+x.toFixed(3):x));}}
   fetch('/log',{method:'POST',body:rows.join('\n')});}
  // Opening move: the camera settles from a slightly higher, wider angle onto the default view.
  const doDrive=Q.get('drive')!=null?Q.get('drive')!=='0':!Q.get('shot')&&!Q.get('nointro');
  if(!doDrive&&!Q.get('shot')&&!Q.get('nointro')){view.a=view.ta+26;view.e=Math.min(84,view.te+17);intro=true;}
  ready=true;
  if(Q.get('set'))Object.assign(st,JSON.parse(Q.get('set')));
  light.headTo=lit(); applyParts(); jump(); if(Q.get('blink'))light.blink=light.blinkTo=1;
  if(doDrive){if(Q.get('drive')==='c')cinema();else driveIn();if(Q.get('drivet')){const T=+Q.get('drivet');while(drive&&drive.t<T){driveStep(1/60);if(cine)cineStep(1/60);}if(drive)drive.frozen=true;if(cine)cine.frozen=true;}}
  app.once('postrender',()=>{document.body.classList.add('has3d');dispatchEvent(new Event('car3d-ready'));});
  if(Q.get('shot')){const post=(p,b)=>fetch(p,{method:'POST',body:b});setTimeout(()=>{app.once('postrender',()=>{post('/save?name='+Q.get('shot'),app.graphicsDevice.canvas.toDataURL('image/png')).then(()=>post('/done',''));});app.renderNextFrame=true;},+(Q.get('wait')||2500));}
 }catch(e){console.error(e);const s=document.querySelector('#status');if(s)s.textContent='加载失败：'+e.message;fetch('/log',{method:'POST',body:'ERR '+(e&&e.stack)}).catch(()=>{});}});
})();
