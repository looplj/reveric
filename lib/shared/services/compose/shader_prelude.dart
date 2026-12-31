// 职责: 注册合成脚本中的着色器与静态网格，按当前局部时钟生成绘制参数。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/shader_compiler.dart
//   lib/shared/services/compose/js_runtime.dart

const composeShaderPrelude = r'''
  const shaderDefs = [], shaderHandles = new WeakMap();
  const fragmentFields = new Set(['name','fragment','uniforms','input','inputs']);
  const meshFields = new Set(['name','fragment','uniforms','grid','attributes','vertex','varyings']);
  const shaderDrawFields = new Set(['params','opacity','blendMode','rect']);
  const dualDrawFields = new Set([...shaderDrawFields,'inputs']);
  const meshDrawFields = new Set(['params','opacity','blendMode']);
  const shaderEffectFields = new Set(['type','params']);
  const shaderSizes = new Map([['float',1],['vec2',2],['vec3',3],['vec4',4]]);
  let shaderVertices = 0, shadersSealed = false;

  function registerShader(opts, mesh) {
    const field = mesh ? 'mesh' : 'fragment';
    if (shadersSealed) { invalid(field, 'register shaders outside frame and audio callbacks'); }
    if (shaderDefs.length >= 8) { invalid(field, 'at most 8 programs per script'); }
    const o = options(field,opts,mesh ? meshFields : fragmentFields);
    flag('fragment.input', o.input);
    const name = o.name ?? field + shaderDefs.length;
    if (typeof name !== 'string' || !name.length || name.length > 64) { invalid(field+'.name','expected 1..64 characters'); }
    const uniforms = o.uniforms ?? {};
    if (typeof uniforms !== 'object' || Array.isArray(uniforms)) { invalid(field+'.uniforms','expected a name to type map'); }
    const keys = Object.keys(uniforms);
    const def = {name, fragment:o.fragment, uniforms:{...uniforms}};
    if (o.inputs !== undefined) {
      if (Object.hasOwn(o, 'input') || !Array.isArray(o.inputs) || o.inputs.length !== 2) {
        invalid('fragment.inputs', 'declare exactly two names without input');
      }
      const [a,b] = o.inputs;
      if (a === b) { invalid('fragment.inputs', 'expected distinct input names'); }
      def.inputs = [a,b];
    } else {
      def.input = o.input ?? false;
    }
    if (mesh) {
      const [cols,rows] = vector('mesh.grid',o.grid,2);
      integer('mesh.grid[0]',cols,1,65534);
      integer('mesh.grid[1]',rows,1,65534);
      const count = (cols+1)*(rows+1);
      shaderVertices += count;
      if (count>65535 || shaderVertices>131072) { invalid('mesh.grid','too many vertices'); }
      if (o.attributes !== undefined) { callback('mesh.attributes',o.attributes); }
      const data = new Float32Array(count*6);
      let k=0;
      for (let i=0;i<=cols;i++) {
        for (let j=0;j<=rows;j++) {
          const u=i/cols, v=j/rows;
          data[k++]=u; data[k++]=v;
          if (o.attributes) {
            const attr=o.attributes(u,v);
            if (!Array.isArray(attr) || attr.length!==4) { invalid('mesh.attributes','expected four numbers'); }
            for (let a=0;a<4;a++) { data[k++]=number('mesh.attributes',attr[a]); }
          } else { k+=4; }
        }
      }
      Object.assign(def,{vertex:o.vertex, grid:[cols,rows], data, varyings:o.varyings ?? {}});
    }
    const id = shaderDefs.length;
    const handle = Object.freeze({});
    shaderHandles.set(handle, {id,mesh,input:def.input === true,inputs:def.inputs && new Set(def.inputs),
      keys,allowed:new Set(keys),uniforms:def.uniforms});
    shaderDefs.push(def);
    return handle;
  }
  const gpu = {
    fragment: source => registerShader(typeof source === 'string' ? {fragment: source} : source, false),
    mesh: opts => registerShader(opts, true),
  };

  function shaderCall(ctx, handle, opts, kind) {
    const spec=shaderHandles.get(handle);
    if (!spec || spec.mesh!==(kind==='drawMesh') || spec.input!==(kind==='effect')) {
      invalid(kind,'expected a matching shader handle (input:true only for effects)');
    }
    const o=options(kind,opts,kind==='effect'?shaderEffectFields:
      spec.mesh?meshDrawFields:spec.inputs?dualDrawFields:shaderDrawFields);
    const params=options(kind+'.params',o.params ?? {},spec.allowed);
    const duration=ctx._shaderDuration ?? ctx.durationFrames;
    // The timeline frame is rounded to the nearest script frame. Its eased progress is continuous.
    const progress=ctx._shaderDuration === undefined && batch.binding?.progress !== undefined
      ? batch.binding.progress : duration===1 ? 1 : clamp(ctx.frame/(duration-1));
    const values=[ctx.t,ctx.frame,progress,number(kind+'.opacity',o.opacity ?? 1,0,1)];
    for (const key of spec.keys) {
      const size=shaderSizes.get(spec.uniforms[key]);
      const value=params[key], field=kind+'.params.'+key;
      if (size===1) { values.push(number(field,value)); }
      else {
        if (!Array.isArray(value) || value.length!==size) { invalid(field,'expected '+size+' numbers'); }
        for (let j=0;j<size;j++) { values.push(number(field,value[j],-Infinity,Infinity,j)); }
      }
      for (let i=size;i<4;i++) { values.push(0); }
    }
    const call={program:spec.id,values};
    if (kind==='effect') { call.type='custom'; }
    else {
      call.op=kind;
      call.blendMode=o.blendMode;
      if (o.rect!==undefined) { layoutRect('drawShader.rect',o.rect); call.rect=copyRect(o.rect); }
    }
    return call;
  }

  function drawFragment(ctx, ops, handle, opts) {
    const call = shaderCall(ctx, handle, opts, 'drawShader');
    const names = shaderHandles.get(handle).inputs;
    // Timeline scripts can have a different logical size from the parent canvas.
    if (!call.rect) { call.rect = [0,0,ctx.width,ctx.height]; }
    if (!names) { ops.push(call); return; }
    const [, , width, height] = call.rect;
    if (width <= 0 || height <= 0) { invalid('drawShader.rect', 'expected positive dimensions'); }
    const inputs = options('drawShader.inputs', opts.inputs, names);
    const draws = [];
    for (const name of names) {
      const draw = Object.hasOwn(inputs,name) ? inputs[name] : undefined;
      const field = 'drawShader.inputs.' + name;
      callback(field, draw);
      draws.push({field, draw});
    }
    // Keep input commands flat for media discovery, timeline substitution and binary packing.
    const start = ops.length, w = ctx.width, h = ctx.height;
    try {
      ops.push(call);
      for (let i = 0; i < draws.length; i++) {
        const {draw, field} = draws[i];
        ctx.width = width;
        ctx.height = height;
        const result = draw(ctx);
        if (result && typeof result.then === 'function') {
          invalid(field, 'expected a synchronous drawing callback');
        }
        ops.push({op:i === 0 ? 'nextShaderInput' : 'endShaderInputs'});
      }
    } catch (e) {
      ops.length = start;
      throw e;
    } finally {
      ctx.width = w;
      ctx.height = h;
    }
  }
''';
