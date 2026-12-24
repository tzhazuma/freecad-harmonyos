import fc from 'libfreecad_napi.so';
import common from '@ohos.app.ability.common';
import fs from '@ohos.file.fs';

interface InitResult {
  ok: boolean;
  error?: string;
  python?: string;
  freecad?: string;
  freecad_version?: string[];
  occt?: string;
  home?: string;
  user_app_data?: string;
  mod_dirs?: string[];
  libdir?: string;
  import_log?: string;
  output?: string;
}

interface RunResult {
  ok: boolean;
  output?: string;
  error?: string;
}

interface ExportFile {
  path: string;
  bytes: number;
}

interface ExportFiles {
  step?: ExportFile;
  stl?: ExportFile;
  brep?: ExportFile;
}

interface ExportResult {
  ok: boolean;
  error?: string;
  files?: ExportFiles;
}

interface ModelResult {
  ok: boolean;
  kind?: string;
  error?: string;
  volume?: number;
  area?: number;
  bbox?: number[];
  edges?: number;
  faces?: number;
  vertices?: number;
  solids?: number;
  tess_vertices?: number;
  tess_triangles?: number;
  points?: number[];
  indices?: number[];
}

interface ParamMeta {
  name: string;
  min: number;
  max: number;
  step: number;
  def: number;
}

interface ShapeMeta {
  kind: string;
  label: string;
  params: ParamMeta[];
}

const SHAPES: ShapeMeta[] = [
  {
    kind: 'box', label: 'Box', params: [
      { name: 'length', min: 2, max: 60, step: 1, def: 24 },
      { name: 'width', min: 2, max: 60, step: 1, def: 16 },
      { name: 'height', min: 2, max: 60, step: 1, def: 12 },
    ]
  },
  {
    kind: 'cylinder', label: 'Cylinder', params: [
      { name: 'radius', min: 1, max: 30, step: 0.5, def: 8 },
      { name: 'height', min: 2, max: 60, step: 1, def: 20 },
    ]
  },
  {
    kind: 'sphere', label: 'Sphere', params: [
      { name: 'radius', min: 1, max: 30, step: 0.5, def: 10 },
    ]
  },
  {
    kind: 'cone', label: 'Cone', params: [
      { name: 'radius1', min: 0.5, max: 30, step: 0.5, def: 10 },
      { name: 'radius2', min: 0, max: 30, step: 0.5, def: 2 },
      { name: 'height', min: 2, max: 60, step: 1, def: 20 },
    ]
  },
  {
    kind: 'torus', label: 'Torus', params: [
      { name: 'radius1', min: 3, max: 30, step: 0.5, def: 12 },
      { name: 'radius2', min: 0.5, max: 12, step: 0.5, def: 4 },
    ]
  },
];

const BOOL_OPS: string[] = ['none', 'fuse', 'cut', 'common'];

const DEFAULT_PY: string = 'import FreeCAD, Part\n' +
  'b = Part.makeBox(10, 20, 30)\n' +
  'c = Part.makeCylinder(4, 30)\n' +
  's = b.cut(c)\n' +
  'print("FreeCAD", ".".join(FreeCAD.Version()[:3]))\n' +
  'print("volume", round(s.Volume, 3), "faces", len(s.Faces), "edges", len(s.Edges))';

function shapeMeta(kind: string): ShapeMeta {
  for (let i = 0; i < SHAPES.length; i++) {
    if (SHAPES[i].kind === kind) {
      return SHAPES[i];
    }
  }
  return SHAPES[0];
}

function defaultsFor(kind: string): number[] {
  const m = shapeMeta(kind);
  const out: number[] = [];
  for (let i = 0; i < m.params.length; i++) {
    out.push(m.params[i].def);
  }
  return out;
}

@Entry
@Component
struct Index {
  @State versionLine: string = 'FreeCAD HarmonyOS 26.3 — initializing native bridge...';
  @State status: string = '';
  @State kind: string = 'box';
  @State p: number[] = defaultsFor('box');
  @State boolIdx: number = 0;
  @State partnerR: number = 4;
  @State fillet: number = 0;
  @State tolerance: number = 0.5;
  @State zoom: number = 1;
  @State infoLine: string = '';
  @State exportLine: string = '';
  @State pyCode: string = DEFAULT_PY;
  @State pyResult: string = '';

  private filesDir: string = '';
  private canvasReady: boolean = false;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private points: number[] = [];
  private indices: number[] = [];
  private yaw: number = 0.6;
  private pitch: number = 0.45;
  private lastX: number = 0;
  private lastY: number = 0;

  aboutToAppear(): void {
    try {
      const context = getContext(this) as common.UIAbilityContext;
      this.filesDir = context.filesDir;
      const tarPath = this.filesDir + '/fcpython.tar';
      let need: boolean = true;
      try {
        need = !fs.accessSync(tarPath);
      } catch (e) {
        need = true;
      }
      if (need) {
        const bytes: Uint8Array = context.resourceManager.getRawFileContentSync('fcpython.tar');
        const file = fs.openSync(tarPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
        fs.writeSync(file.fd, bytes.buffer);
        fs.closeSync(file);
      }
      const raw: string = fc.initBridge(this.filesDir);
      const st = JSON.parse(raw) as InitResult;
      if (st.ok) {
        const fcVer = st.freecad !== undefined ? st.freecad : '?';
        const pyVer = st.python !== undefined ? st.python : '?';
        const occVer = st.occt !== undefined && st.occt !== '' ? st.occt : 'OCCT 7.9.3';
        this.versionLine = `FreeCAD ${fcVer} (App+Part, ${occVer}) · CPython ${pyVer} · bridge ${fc.abiVersion()}`;
        this.status = 'native bridge ready · home ' + (st.home !== undefined ? st.home : '?');
      } else {
        this.versionLine = 'bridge init failed';
        const msg = st.error !== undefined ? st.error : 'unknown error';
        const out = st.output !== undefined ? st.output : '';
        this.status = msg + (out !== '' ? ' | ' + out : '');
      }
    } catch (e) {
      this.versionLine = 'init exception';
      this.status = JSON.stringify(e);
    }
    this.reload();
  }

  paramsJson(): string {
    const m = shapeMeta(this.kind);
    let body: string = '';
    for (let i = 0; i < m.params.length; i++) {
      if (i > 0) {
        body += ',';
      }
      body += `"${m.params[i].name}":${this.p[i]}`;
    }
    const op: string = BOOL_OPS[this.boolIdx];
    let s: string = '{' + body;
    if (this.fillet > 0) {
      s += `,"fillet":${this.fillet}`;
    }
    s += `,"tolerance":${this.tolerance}`;
    if (op !== 'none') {
      let tx: number = 0;
      let ty: number = 0;
      if (this.kind === 'box') {
        tx = this.p[0] / 2;
        ty = this.p[1] / 2;
      }
      s += `,"a":{"kind":"${this.kind}","params":{${body}}}`;
      s += `,"b":{"kind":"cylinder","params":{"radius":${this.partnerR},"height":60},"translate":[${tx},${ty},-10]}`;
    }
    s += '}';
    return s;
  }

  effectiveKind(): string {
    const op: string = BOOL_OPS[this.boolIdx];
    return op === 'none' ? this.kind : op;
  }

  reload(): void {
    if (this.filesDir === '') {
      return;
    }
    if (!this.versionLine.startsWith('FreeCAD')) {
      return;
    }
    const raw: string = fc.modelPrimitive(this.effectiveKind(), this.paramsJson());
    const r = JSON.parse(raw) as ModelResult;
    if (!r.ok) {
      this.status = 'model error: ' + (r.error !== undefined ? r.error : '?');
      return;
    }
    this.points = r.points !== undefined ? r.points : [];
    this.indices = r.indices !== undefined ? r.indices : [];
    const vol = r.volume !== undefined ? r.volume : 0;
    const area = r.area !== undefined ? r.area : 0;
    const bb = r.bbox !== undefined ? r.bbox : [0, 0, 0, 0, 0, 0];
    this.infoLine = `Volume ${vol} · Area ${area} · Faces ${r.faces} · Edges ${r.edges} · Vertices ${r.vertices} · Solids ${r.solids}\n` +
      `BBox [${bb[0]}, ${bb[1]}, ${bb[2]}] → [${bb[3]}, ${bb[4]}, ${bb[5]}] · OCCT tessellation: ${r.tess_vertices} verts / ${r.tess_triangles} tris`;
    this.status = `Part/OCCT: ${this.effectiveKind()} built & tessellated`;
    this.drawShape();
  }

  selectKind(k: string): void {
    this.kind = k;
    this.p = defaultsFor(k);
    if (k !== 'box' && k !== 'cylinder' && BOOL_OPS[this.boolIdx] !== 'none') {
      this.boolIdx = 0;
    }
    this.reload();
  }

  updateParam(j: number, v: number): void {
    const next: number[] = [];
    for (let i = 0; i < this.p.length; i++) {
      next.push(i === j ? v : this.p[i]);
    }
    this.p = next;
    this.reload();
  }

  cycleBool(): void {
    this.boolIdx = (this.boolIdx + 1) % BOOL_OPS.length;
    this.reload();
  }

  runConsole(): void {
    const raw: string = fc.runPython(this.pyCode);
    const r = JSON.parse(raw) as RunResult;
    let txt: string = '';
    if (r.output !== undefined && r.output !== '') {
      txt += r.output;
    }
    if (r.ok) {
      txt = txt !== '' ? txt : '(no output)';
    } else {
      txt += '\n[error] ' + (r.error !== undefined ? r.error : '?');
    }
    this.pyResult = txt;
  }

  exportModel(): void {
    const dir: string = this.filesDir + '/fc';
    const raw: string = fc.exportModel(this.effectiveKind(), this.paramsJson(), dir);
    const r = JSON.parse(raw) as ExportResult;
    if (!r.ok) {
      this.exportLine = 'export failed: ' + (r.error !== undefined ? r.error : '?');
      return;
    }
    const f = r.files;
    let line: string = 'Exported by Part/OCCT:';
    if (f !== undefined) {
      if (f.step !== undefined) {
        line += `\nSTEP ${f.step.bytes} B → ${f.step.path}`;
      }
      if (f.stl !== undefined) {
        line += `\nSTL ${f.stl.bytes} B → ${f.stl.path}`;
      }
      if (f.brep !== undefined) {
        line += `\nBREP ${f.brep.bytes} B → ${f.brep.path}`;
      }
    }
    this.exportLine = line;
  }

  drawShape(): void {
    if (!this.canvasReady) {
      return;
    }
    const w: number = this.ctx.width;
    const h: number = this.ctx.height;
    const ctx = this.ctx;
    ctx.fillStyle = '#0b1220';
    ctx.fillRect(0, 0, w, h);
    const pts = this.points;
    const idx = this.indices;
    const nv: number = Math.floor(pts.length / 3);
    const nt: number = Math.floor(idx.length / 3);
    if (nv < 3 || nt < 1) {
      return;
    }
    // bounding box centre + radius
    let minX: number = pts[0], maxX: number = pts[0];
    let minY: number = pts[1], maxY: number = pts[1];
    let minZ: number = pts[2], maxZ: number = pts[2];
    for (let i = 1; i < nv; i++) {
      const x = pts[i * 3], y = pts[i * 3 + 1], z = pts[i * 3 + 2];
      if (x < minX) { minX = x; } if (x > maxX) { maxX = x; }
      if (y < minY) { minY = y; } if (y > maxY) { maxY = y; }
      if (z < minZ) { minZ = z; } if (z > maxZ) { maxZ = z; }
    }
    const cx: number = (minX + maxX) / 2;
    const cy0: number = (minY + maxY) / 2;
    const cz: number = (minZ + maxZ) / 2;
    const span: number = Math.max(maxX - minX, Math.max(maxY - minY, maxZ - minZ));
    const scale: number = (Math.min(w, h) * 0.40) / Math.max(span * 0.5, 0.001) * this.zoom;
    const cyaw: number = Math.cos(this.yaw);
    const syaw: number = Math.sin(this.yaw);
    const cp: number = Math.cos(this.pitch);
    const sp: number = Math.sin(this.pitch);
    // view space: X right, Y depth (away), Z up -> screen (sx, sy)
    const vx = new Array<number>(nv);
    const vy = new Array<number>(nv);
    const vz = new Array<number>(nv);
    const sx = new Array<number>(nv);
    const sy = new Array<number>(nv);
    for (let i = 0; i < nv; i++) {
      const dx: number = pts[i * 3] - cx;
      const dy: number = pts[i * 3 + 1] - cy0;
      const dz: number = pts[i * 3 + 2] - cz;
      const x1: number = dx * cyaw - dy * syaw;
      const y1: number = dx * syaw + dy * cyaw;
      const y2: number = y1 * cp - dz * sp;
      const z2: number = y1 * sp + dz * cp;
      vx[i] = x1;
      vy[i] = y2;
      vz[i] = z2;
      sx[i] = w / 2 + x1 * scale;
      sy[i] = h / 2 - z2 * scale;
    }
    const order: number[] = [];
    const depth: number[] = new Array<number>(nt);
    for (let t = 0; t < nt; t++) {
      order.push(t);
      const a = idx[t * 3], b = idx[t * 3 + 1], c = idx[t * 3 + 2];
      depth[t] = (vy[a] + vy[b] + vy[c]) / 3;
    }
    order.sort((a: number, b: number) => depth[b] - depth[a]);
    // light direction (in view space), normalized
    const lx: number = 0.35, ly: number = -0.55, lz: number = 0.76;
    for (let oi = 0; oi < nt; oi++) {
      const t = order[oi];
      const a = idx[t * 3], b = idx[t * 3 + 1], c = idx[t * 3 + 2];
      const e1x = vx[b] - vx[a], e1y = vy[b] - vy[a], e1z = vz[b] - vz[a];
      const e2x = vx[c] - vx[a], e2y = vy[c] - vy[a], e2z = vz[c] - vz[a];
      let nx = e1y * e2z - e1z * e2y;
      let ny = e1z * e2x - e1x * e2z;
      let nz = e1x * e2y - e1y * e2x;
      const nl: number = Math.sqrt(nx * nx + ny * ny + nz * nz);
      if (nl < 1e-12) {
        continue;
      }
      nx /= nl; ny /= nl; nz /= nl;
      // two-sided diffuse: inward-facing normals still lit (open tessellations)
      let d: number = nx * lx + ny * ly + nz * lz;
      if (d < 0) { d = -d * 0.55; }
      let bright: number = 0.22 + 0.78 * d;
      if (bright > 1.0) { bright = 1.0; }
      const r: number = Math.round(96 * bright + 22);
      const g: number = Math.round(158 * bright + 18);
      const bl: number = Math.round(232 * bright + 16);
      ctx.fillStyle = `rgb(${r},${g},${bl})`;
      ctx.strokeStyle = ctx.fillStyle;
      ctx.lineWidth = 0.5;
      ctx.beginPath();
      ctx.moveTo(sx[a], sy[a]);
      ctx.lineTo(sx[b], sy[b]);
      ctx.lineTo(sx[c], sy[c]);
      ctx.closePath();
      ctx.fill();
      ctx.stroke();
    }
  }

  build() {
    Scroll() {
      Column({ space: 8 }) {
        Text('FreeCAD HarmonyOS 26.3')
          .fontSize(24)
          .fontWeight(FontWeight.Bold)
          .width('100%')
        Text(this.versionLine)
          .fontSize(10)
          .fontColor('#555555')
          .width('100%')
        Text(this.status)
          .fontSize(10)
          .fontColor('#1d4ed8')
          .width('100%')

        Canvas(this.ctx)
          .width(336)
          .height(280)
          .backgroundColor('#0b1220')
          .borderRadius(8)
          .onReady(() => {
            this.canvasReady = true;
            this.drawShape();
          })
          .onTouch((event: TouchEvent) => {
            if (event.touches.length === 0) {
              return;
            }
            if (event.type === TouchType.Down) {
              this.lastX = event.touches[0].x;
              this.lastY = event.touches[0].y;
            } else if (event.type === TouchType.Move && event.touches.length === 1) {
              const dx: number = event.touches[0].x - this.lastX;
              const dy: number = event.touches[0].y - this.lastY;
              this.lastX = event.touches[0].x;
              this.lastY = event.touches[0].y;
              this.yaw += dx * 0.012;
              this.pitch += dy * 0.012;
              if (this.pitch > 1.5) { this.pitch = 1.5; }
              if (this.pitch < -1.5) { this.pitch = -1.5; }
              this.drawShape();
            }
          })

        Text('Drag on the canvas to orbit · OCCT triangles shaded in ArkUI Canvas')
          .fontSize(10).fontColor('#6b7280').width('100%')
        Text(this.infoLine).fontSize(11).fontColor('#0f172a').width('100%')

        Text('Primitive (Part.makeBox / makeCylinder / makeSphere / makeCone / makeTorus)')
          .fontSize(12).fontWeight(FontWeight.Medium).width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(SHAPES, (s: ShapeMeta) => {
            Button(s.label).fontSize(11).height(26).margin({ right: 6, bottom: 4 })
              .backgroundColor(this.kind === s.kind ? '#2563eb' : '#64748b')
              .onClick(() => { this.selectKind(s.kind); })
          }, (s: ShapeMeta) => s.kind)
        }.width('100%')

        ForEach(shapeMeta(this.kind).params, (pm: ParamMeta, j: number) => {
          Row({ space: 6 }) {
            Text(pm.name).fontSize(11).fontColor('#334155').width(56)
            Slider({ value: this.p[j], min: pm.min, max: pm.max, step: pm.step, style: SliderStyle.OutSet })
              .layoutWeight(1)
              .onChange((v: number) => { this.updateParam(j, v); })
            Text(this.p[j].toFixed(pm.step < 1 ? 1 : 0)).fontSize(11).fontColor('#0f172a').width(36)
          }.width('100%')
        }, (pm: ParamMeta, j: number) => `${this.kind}-${pm.name}`)

        Row({ space: 6 }) {
          Text('fillet').fontSize(11).fontColor('#334155').width(56)
          Slider({ value: this.fillet, min: 0, max: 4, step: 0.25, style: SliderStyle.OutSet })
            .layoutWeight(1)
            .onChange((v: number) => { this.fillet = v; this.reload(); })
          Text(this.fillet.toFixed(2)).fontSize(11).fontColor('#0f172a').width(36)
        }.width('100%')

        Row({ space: 6 }) {
          Text('tess').fontSize(11).fontColor('#334155').width(56)
          Slider({ value: this.tolerance, min: 0.1, max: 2, step: 0.1, style: SliderStyle.OutSet })
            .layoutWeight(1)
            .onChange((v: number) => { this.tolerance = v; this.reload(); })
          Text(this.tolerance.toFixed(1)).fontSize(11).fontColor('#0f172a').width(36)
        }.width('100%')

        Row({ space: 6 }) {
          Text('zoom').fontSize(11).fontColor('#334155').width(56)
          Slider({ value: this.zoom, min: 0.3, max: 3, step: 0.1, style: SliderStyle.OutSet })
            .layoutWeight(1)
            .onChange((v: number) => { this.zoom = v; this.drawShape(); })
          Text(this.zoom.toFixed(1)).fontSize(11).fontColor('#0f172a').width(36)
        }.width('100%')

        Text('Boolean (OCCT BRepAlgoAPI via Part shape fuse/cut/common)')
          .fontSize(12).fontWeight(FontWeight.Medium).width('100%')
        Row({ space: 6 }) {
          Button(`op: ${BOOL_OPS[this.boolIdx]}`).fontSize(11).height(28)
            .onClick(() => { this.cycleBool(); })
          Text('partner cyl radius').fontSize(11).fontColor('#334155').layoutWeight(1)
          Slider({ value: this.partnerR, min: 1, max: 20, step: 0.5, style: SliderStyle.OutSet })
            .layoutWeight(1)
            .onChange((v: number) => { this.partnerR = v; this.reload(); })
          Text(this.partnerR.toFixed(1)).fontSize(11).width(30)
        }.width('100%')

        Button('Export STEP + STL + BREP to app filesDir').fontSize(12).height(30)
          .onClick(() => { this.exportModel(); })
        Text(this.exportLine).fontSize(10).fontColor('#0f172a').width('100%')

        Text('FreeCAD Python console (runPython → embedded CPython 3.11.9 + FreeCAD/Part)')
          .fontSize(12).fontWeight(FontWeight.Medium).width('100%')
        TextArea({ text: this.pyCode, placeholder: 'import FreeCAD, Part' })
          .fontSize(11).height(120).width('100%')
          .onChange((v: string) => { this.pyCode = v; })
        Button('Run Python').fontSize(12).height(30)
          .onClick(() => { this.runConsole(); })
        Text(this.pyResult).fontSize(10).fontColor('#0f172a').width('100%')
          .padding(6).backgroundColor('#f1f5f9').borderRadius(6)

        Text('FreeCAD 26.3 non-GUI core (Base + App + Part/OCCT 7.9.3 + Materials) and CPython 3.11.9 are cross-compiled for aarch64-unknown-linux-ohos (musl) and called from ArkUI NAPI. Not yet tested on a physical HarmonyOS device or emulator.')
          .fontSize(10).fontColor('#6b7280').width('100%')
      }
      .padding(14)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#ffffff')
  }
}
