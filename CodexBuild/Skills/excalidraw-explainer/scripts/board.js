/* Pure renderer shared by Node and the macOS JavaScriptCore context.
 * Inputs are plain data. No evaluation, DOM, file access, or remote images.
 */
"use strict";

const EXPLAINER_THEMES = Object.freeze({
  studio:     ["#E1F0FF", "#D9F6E6", "#FFEDC4", "#FFE3E5", "#EBE6FC", "#176654", "#B35A0B"],
  lagoon:     ["#D9F2F2", "#D8F4EB", "#FFF1D5", "#FFE1E1", "#DBEBFA", "#166357", "#9C5B10"],
  clay:       ["#FFE3D6", "#E3F0D9", "#FFF0C5", "#FCDADD", "#F3E3ED", "#7C4931", "#9D4723"],
  monochrome: ["#F5F5F5", "#DCDCDC", "#E8E8E8", "#D1D1D1", "#EAEAEA", "#313131", "#333333"]
});
const EXPLAINER_NAMES = Object.freeze({
  flow: "机制与反馈", swimlane: "路径对照", experiment: "诊断矩阵",
  architecture: "分层架构", timeline: "耗时对比"
});
const tones = ["blue", "green", "orange", "pink", "violet", "gray"];
const has = (o, k) => Object.prototype.hasOwnProperty.call(o, k);
const requirePlan = (ok, reason) => { if (!ok) throw new Error(reason); };
const chars = s => Array.from(s).length;
function checkText(s, max, field, allowEmpty = true) {
  requirePlan(typeof s === "string" && chars(s) <= max && (allowEmpty || s.trim()) &&
    !/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/.test(s),
    field + " 缺失、过长或含控制字符。上限为 " + max + " 字。");
}
function validateExplainer(p) {
  requirePlan(p && typeof p === "object" && typeof p.layout === "string" && has(EXPLAINER_NAMES, p.layout), "请选择讲解模式支持的五种构图之一。");
  checkText(p.title, 100, "标题", false);
  checkText(p.subtitle, 240, "副标题");
  checkText(p.message, 8000, "读图说明");
  const {groups, nodes, edges, layout} = p;
  requirePlan(Array.isArray(nodes) && nodes.length && nodes.length <= 48, "单图需有 1 至 48 个节点。");
  requirePlan(Array.isArray(edges) && edges.length <= 72, "单图最多 72 条边。");
  requirePlan(Array.isArray(groups) && groups.length <= 8, "分组须为数组，最多 8 项。");
  groups.forEach(g => checkText(g, 50, "分组名", false));
  const byId = new Map(), cells = new Set(), rs = new Set(), cs = new Set();
  const warnings = new Set();
  let rows = 0, cols = 0;
  for (const n of nodes) {
    requirePlan(n && typeof n === "object", "节点应该是对象。");
    checkText(n.id, 64, "节点 id", false);
    checkText(n.label, 100, "节点名称", false);
    checkText(n.detail, 130, "节点补充文字");
    requirePlan(!byId.has(n.id), "重复的节点 id，请为每个节点单独编号。");
    requirePlan(["rectangle","ellipse","diamond","text"].includes(n.shape) && tones.includes(n.color), "形状或颜色不在约定范围内。");
    const r = n.row, c = n.column;
    requirePlan(Number.isInteger(r) && r >= 0 && r < 8 && Number.isInteger(c) && c >= 0 && c < 6, "限 6 列、8 行，从 0 编号。可将局部另画一张。");
    requirePlan(!cells.has(r*6+c), "多个节点占用同一格，请先调整行列。");
    byId.set(n.id,n); cells.add(r*6+c); rs.add(r); cs.add(c);
    rows = Math.max(rows,r+1); cols = Math.max(cols,c+1);
  }
  requirePlan(rs.size === rows && cs.size === cols, "行列须分别从 0 连续编号，不能留整行或整列空白。");
  const unique = new Set(), degree = new Map();
  for (const e of edges) {
    requirePlan(e && byId.has(e.from) && byId.has(e.to) && e.from !== e.to, "存在悬空连线或自连。请检查节点 id。");
    checkText(e.label, 36, "边标签");
    const pair = JSON.stringify([e.from,e.to,e.label.trim()]);
    requirePlan(!unique.has(pair), "有完全重复的连线。");
    unique.add(pair);
    const a=byId.get(e.from), b=byId.get(e.to);
    degree.set(e.from,1+(degree.get(e.from)||0));
    if (a.shape === "diamond" && !e.label.trim()) warnings.add("判断的出口尚未写明条件。");
    if (layout === "flow" && b.column < a.column && !e.label.trim()) warnings.add("向左的回线请补充触发时机或回传内容。");
    if (layout === "swimlane" && a.row !== b.row && !e.label.trim()) warnings.add("请确认跨方案连线确实表示交接。");
  }
  if (layout === "flow" && nodes.length>1 && edges.length===0)
    warnings.add("流程中没有明确连线，请核对已知的先后关系，或改用并列分组。");
  if (layout === "flow" && nodes.some(n => n.shape === "diamond" && (degree.get(n.id)||0) < 2))
    warnings.add("有判断节点的去向不足两条，核对缺失的条件。");
  const count = {flow:0, swimlane:rows, architecture:rows, experiment:cols, timeline:0}[layout];
  requirePlan(groups.length === count, "这种构图的 groups 应有 " + count + " 项，请按行或表头填写。");
  if (layout === "experiment") {
    requirePlan(!edges.length && cells.size === rows*cols && cols>=2,
      "矩阵需至少两列，填满各格并移除连线。未知项填“待确认”。");
  }
  let times=[];
  if (layout === "timeline") {
    requirePlan(!edges.length && cols===1 && rows>=2 && p.subtitle.trim(), "耗时对比至少需要两项，每行一项。副标题写明测量口径与来源，不连箭头。");
    let unit;
    for (const n of nodes) {
      const m = /^(\d{1,12}(?:\.\d{1,9})?) (ms|s|min|h)$/.exec(n.detail.trim());
      requirePlan(m && (!unit || m[2]===unit), "耗时必须使用同一单位和非负数字，例如 4 s。口径不明时请改用流程图。");
      unit=m[2]; times[n.row]=Number(m[1]);
    }
  }
  if (!p.subtitle.trim()) warnings.add("副标题可以补充一句结论或适用前提。");
  if (nodes.length > 10 && layout==="flow") warnings.add("可把一条完整路径作为总览，其余内容拆成局部。");
  return {rows,cols,times,warnings};
}

// Conservative CJK and Latin widths avoid overflow when a different font is installed.
function textWidth(s, size) {
  let w = 0;
  for (const ch of s) {
    const c = ch.codePointAt(0);
    w += c > 255 ? 1.02 : /[ilj.,:;| '\-]/.test(ch) ? .36 : /[WM@%&#]/.test(ch) ? .91 : .64;
  }
  return Math.ceil(w * size);
}
function wrapText(s, size, width) {
  return s.split(/\r?\n/).flatMap(line => {
    const out = [];
    let cur="";
    for (const word of line.trim().match(/[A-Za-z0-9_./+\-]+|\s+|./gu) || []) {
      if (cur && textWidth(cur+word,size)>width) { out.push(cur.trimEnd()); cur=""; }
      if (!cur && !word.trim()) continue;
      for (const ch of word) {
        if (cur && textWidth(cur+ch,size)>width) { out.push(cur.trimEnd()); cur=""; }
        cur+=ch;
      }
    }
    if (cur.trim()) out.push(cur.trimEnd());
    // Keep short CJK endings with their preceding characters. Preserve
    // deliberate newlines and avoid pulling a suffix from an English word.
    if (out.length>1 && chars(out.at(-1))===1) {
      const prior=Array.from(out.at(-2));
      const last=out.at(-1);
      const moved=prior.slice(-2).join("");
      if (prior.length>=5 && /^[\u3400-\u9fff]{2}$/u.test(moved) && textWidth(moved+last,size)<=width) {
        out[out.length-2]=prior.slice(0,-2).join("").trimEnd();
        out[out.length-1]=moved+last;
      }
    }
    return out;
  });
}
const digits="0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz";
function fracIndex(k) {
  if (k<62) return "a"+digits[k];
  const i=k-62;
  return "b"+digits[Math.floor(i/62)]+digits[i%62];
}
function buildExplainer(plan, options={}) {
  const {rows,cols,times,warnings}=validateExplainer(plan);
  const {layout,nodes,edges,groups}=plan;
  const {palette="studio",prefix="board",updated=Date.now()}=options;
  requirePlan(typeof palette === "string" && has(EXPLAINER_THEMES,palette), "未知的配色方案。");
  requirePlan(/^[a-zA-Z0-9_-]{1,64}$/.test(prefix), "无效的文件标识。");
  const colors=EXPLAINER_THEMES[palette], mono=palette==="monochrome";
  const ink=mono?"#222222":"#21292E", muted=mono?"#515151":"#475762", faint=mono?"#C8C8C8":"#C5D0D4";
  const bg=role=>role==="gray"?"#FFFFFF":colors[tones.indexOf(role)];
  const els=[], index=new Map(), boxes=new Map();
  const focus=options.focus, directed=focus!==undefined;
  if(directed) requirePlan(nodes.some(n=>n.id===focus),"重点必须对应现有节点。");
  const accent=mono?ink:colors[5], roles=Object.create(null);
  // Stable semantic roles stay in memory. A newly inserted copy always gets
  // fresh identifiers. Only a verified in-place edit may reuse an old ID.
  function mark(element,...parts) {
    if (directed && element) roles[JSON.stringify([element.type,...parts])]=element.id;
    return element;
  }
  let seed=17617;
  const random=()=>seed=(seed*16807)%2147483647;
  function add(type,x,y,width,height,style={}) {
    const e={type,id:prefix+"-e"+(els.length+1), x,y,width,height,angle:0, index:fracIndex(els.length),
      version:1,versionNonce:random(),seed:random(),strokeColor:ink,strokeWidth:2,strokeStyle:"solid",
      backgroundColor:"transparent",fillStyle:"solid",roughness:1,roundness:type==="rectangle"?{type:3}:null,
      opacity:100,groupIds:[],frameId:null,boundElements:null,updated,isDeleted:false,locked:false,link:null,...style};
    index.set(e.id,e); els.push(e);
    return e;
  }
  function bind(parent,e) {
    parent.boundElements=(parent.boundElements||[]).concat({id:e.id,type:e.type});
  }
  function text(lines,x,cy,size,{align="left",color=ink,owner=null,groupIds=[],position}={}) {
    if (!lines.length) return;
    const content=lines.join("\n"), w=Math.max(...lines.map(s=>textWidth(s,size)),1), h=lines.length*size*1.25;
    const e=add("text",align==="center"?x-w/2:align==="right"?x-w:x,cy-h/2,w,h,{
      fontSize:size,fontFamily:5,roughness:0,strokeColor:color,strokeWidth:1,
      text:content,originalText:content,textAlign:align,verticalAlign:owner?"middle":"top",autoResize:true,
      lineHeight:1.25,containerId:owner?owner.id:null,groupIds:owner?owner.groupIds:groupIds,
      ...(position===undefined?{}:{labelPosition:position})
    });
    if(owner) bind(owner,e);
    return e;
  }
  function line(x1,y1,x2,y2,color=faint,strokeWidth=1,groupIds=[]) {
    return add("line",x1,y1,Math.abs(x2-x1),Math.abs(y2-y1),{
      strokeColor:color,strokeWidth,roughness:0,points:[[0,0],[x2-x1,y2-y1]],groupIds,
      startBinding:null,endBinding:null,startArrowhead:null,endArrowhead:null
    });
  }
  function heading(width) {
    const w=Math.max(720,width);
    const title=wrapText(plan.title,40,w-40), sub=wrapText(plan.subtitle,23,w-40);
    const gid=[prefix+"-heading"];
    mark(text(title,26,18+25*title.length,40,{groupIds:gid}),"title");
    let y=18+50*title.length;
    if(sub.length) {
      mark(text(sub,28,y+10+14.375*sub.length,23,{color:muted,groupIds:gid}),"answer");
      y+=10+28.75*sub.length;
    }
    mark(line(28,y+23,114,y+23,colors[5],4,gid),"cap");
    mark(line(117,y+23,w-16,y+23,faint,1,gid),"rule");
    return Math.ceil(y)+62;
  }
  function gridCard(n, cx,cy,w,h,lines,size,style={}) {
    const kind=style.kind||n.shape, note=kind==="text";
    // Labels with connections use transparent containers, keeping their endpoints editable.
    const e=add(note?"rectangle":kind,cx-w/2,cy-h/2,w,h,{
      strokeColor:note?"transparent":style.strokeColor||ink,
      strokeWidth:style.strokeWidth||2,backgroundColor:note?"transparent":style.fill||bg(n.color),
      roughness:style.roughness===undefined?1:style.roughness
    });
    if(n.id===focus) {
      e.strokeWidth=4; e.strokeColor=accent;
      e.backgroundColor=mono?"#DCDCDC":colors[1];
    }
    mark(e,"node",n.id);
    mark(text(lines,cx,cy,size,{align:"center",owner:e,color:n.id===focus?accent:ink}),"label",n.id);
    boxes.set(n.id,{cx,cy,w,h,node:n,shape:e});
  }

  function matrix(){
    const widths=groups.map((g,c)=>{
      const texts=[g,...nodes.filter(n=>n.column===c).flatMap(n=>[n.label,n.detail])];
      return Math.min(390,Math.max(c?258:240, ...texts.map(t=>textWidth(t,23)+55)));
    });
    const width=widths.reduce((a,b)=>a+b,0)+52, top=heading(width);
    const headers=groups.map((s,c)=>wrapText(s,23,widths[c]-25));
    const hh=Math.max(...headers.map(l=>l.length))*29+24;
    let left=26,y=top+hh;
    for(let c=0;c<cols;c++){
      mark(text(headers[c],left+widths[c]/2,top+hh/2-2,23,{align:"center",color:colors[5]}),"header",c);
      left+=widths[c];
    }
    line(26,y,width-26,y,ink,2);
    for(let r=0;r<rows;r++){
      const cells=nodes.filter(n=>n.row===r).sort((a,b)=>a.column-b.column).map(n=>{
        const lines=wrapText([n.label,n.detail].filter(Boolean).join("\n"),22,widths[n.column]-48);
        return {n,lines};
      });
      const h=54+Math.max(...cells.map(x=>x.lines.length))*28;
      left=26;
      for (const {n,lines} of cells) {
        const w=widths[n.column];
        gridCard(n,left+w/2,y+h/2,w-18,h-22,lines,22,
          {kind:"rectangle",fill:bg(n.color),strokeColor:"transparent",roughness:0});
        left+=w;
      }
      y+=h;
      line(26,y,width-26,y,r===rows-1?ink:faint,r===rows-1?2:1);
    }
  }
  function durations(){
    const sorted=nodes.slice().sort((a,b)=>a.row-b.row);
    const labels=sorted.map(n=>wrapText(n.label,24,285));
    const labelWidth=Math.max(170,...labels.flat().map(s=>textWidth(s,24)+36));
    const max=Math.max(...times), axis=660, x=32+labelWidth;
    const w=x+axis+Math.max(158,...nodes.map(n=>textWidth(n.detail,25)+48));
    const top=heading(w)+20;
    let y=top;
    for (const n of sorted) {
      const gid=[prefix+"-bar"+n.row], width=max===0?0:axis*times[n.row]/max;
      const height=Math.max(104,labels[n.row].length*30+38);
      const cy=y+height/2;
      const prominent=n.id===focus;
      mark(text(labels[n.row],x-28,cy,24,{align:"right",groupIds:gid,color:prominent?accent:ink}),"label",n.id);
      if (width>0) {
        if(width<2) warnings.add("极小值在当前比例下不足两个像素，请核对旁边的数字。");
        mark(add("rectangle",x,cy-23,width,46,{roughness:0,strokeWidth:prominent?3:1,roundness:null,
          strokeColor:prominent?accent:ink,
          backgroundColor:prominent?accent:n.color==="gray"?(mono?"#ECECEC":"#E4E9ED"):bg(n.color),groupIds:gid}),"bar",n.id);
      }
      mark(text([n.detail.trim()],x+width+20,cy,25,{color:prominent?accent:ink,groupIds:gid}),"value",n.id);
      y+=height;
    }
    line(x,top-4,x,y,ink,2);
    line(x,y,x+axis,y,ink);
    const unit=sorted[0].detail.trim().split(" ")[1];
    // Use round, readable increments while preserving the exact scale of each bar.
    const magnitude=max>0?10**Math.floor(Math.log10(max/6)):1;
    const step=([1,2,2.5,5,10].find(f=>f*magnitude>=max/7)||10)*magnitude;
    const count=max>0?Math.floor(max/step+1e-9):0;
    let right=-Infinity;
    for (let k=0;k<=count;k++) {
      const tick=x+(max?axis*k*step/max:0);
      const value=String(Number((k*step).toPrecision(8)))+" "+unit;
      const half=textWidth(value,17)/2;
      if(tick-half < right+12) continue;
      line(tick,y,tick,y+9,ink,1);
      text([value],tick,y+29,17,{align:"center",color:muted});
      right=tick+half;
    }
  }
  function graph(){
    const grouped=groups.length>0;
    const rawWidths=nodes.flatMap(n=>[textWidth(n.label,24),textWidth(n.detail,22)]);
    // A revised label wraps inside the same grid instead of resizing every card.
    const w=directed?244:Math.min(350,Math.max(210,...rawWidths.map(a=>a+40)));
    const labelW=Math.max(0,...edges.map(e=>textWidth(e.label,18)));
    const dx=directed?132:Math.min(234,Math.max(103,labelW+53));
    const dy=grouped?(edges.length?111:67):122;
    const names=groups.map(g=>wrapText(g,22,218));
    const side=grouped?(directed?266:Math.max(147,...names.flat().map(s=>textWidth(s,22)+48))):0;
    const fitted=nodes.map(n=>{
      const kind=n.shape, scale=kind==="ellipse" ? .68 : kind==="diamond" ? .47 : 1;
      const compact=directed && kind==="diamond";
      const size=compact?20:(kind==="diamond"||n.detail)?22:24;
      const lines=wrapText([n.label,n.detail].filter(Boolean).join("\n"),size,compact?w*.5-14:w*scale-28);
      const h=Math.ceil((lines.length*size*1.25+22)/scale);
      return {n,lines,size,h};
    });
    const heights=Array.from({length:rows},(_,r)=>Math.max(100, (names[r]?.length||0)*28+28,
      ...fitted.filter(f=>f.n.row===r).map(f=>f.h)));
    const width=side+w*cols+dx*(cols-1)+96, fullWidth=Math.max(width,750);
    let y=heading(fullWidth);
    const x0=(fullWidth-width)/2+48;
    const hasSkip=edges.some(e=>{
      const a=nodes.find(n=>n.id===e.from),b=nodes.find(n=>n.id===e.to);
      return a.row===0 && b.row===0 && Math.abs(a.column-b.column)>1;
    });
    if(hasSkip) y+=54;
    const rowsY=[];
    for(let r=0;r<rows;r++){
      const h=heights[r];
      if(grouped){
        const gid=[prefix+"-band"+r];
        if (layout==="architecture") {
          add("rectangle",x0-24,y-21,width-48,h+42,{roughness:0,strokeWidth:1,strokeColor:faint,
            backgroundColor:r%2===0?(mono?"#FAFAFA":"#F8FAFA"):"transparent",groupIds:gid});
        } else if (r) {
          line(x0-12,y-dy/2,fullWidth-x0+12,y-dy/2,faint,1,gid);
        }
        mark(text(names[r],x0+(side-24)/2,y+h/2,22,{align:"center",color:colors[5],groupIds:gid}),"band",r);
      }
      rowsY.push(y+h/2);
      y+=h+dy;
    }
    for(const {n,lines,size,h} of fitted) {
      const cx=x0+side+n.column*(w+dx)+w/2;
      gridCard(n,cx,rowsY[n.row],w,Math.max(94,h),lines,size);
    }
    const occurrences=new Map();
    const connect=directed?routeDirector:connectExplainer;
    connect(edges,boxes,dx,dy,warnings,(points,from,to,label,labelAt,returning)=>{
      const [x,y]=points[0];
      const extrema=i=>Math.max(...points.map(p=>p[i]))-Math.min(...points.map(p=>p[i]));
      function attachment(b,p) {
        return {elementId:b.shape.id,mode:"orbit",focus:0,gap:6,
          fixedPoint:[(p[0]-b.shape.x)/b.w,(p[1]-b.shape.y)/b.h]};
      }
      const e=add("arrow",x,y,extrema(0),extrema(1),{
        roughness:0,strokeColor:returning?colors[6]:ink,
        points:points.map(([x1,y1])=>[x1-x,y1-y]),elbowed:false,startArrowhead:null,endArrowhead:"arrow",
        startBinding:attachment(from,points[0]),endBinding:attachment(to,points[points.length-1])
      });
      const pair=[from.node.id,to.node.id], key=JSON.stringify(pair), order=occurrences.get(key)||0;
      occurrences.set(key,order+1);
      if (directed) {
        const primary=pair.includes(focus);
        e.strokeWidth=primary?3:2;
        e.strokeColor=primary?accent:returning?colors[6]:muted;
      }
      mark(e,"edge",...pair,order);
      bind(from.shape,e); bind(to.shape,e);
      if(label.length) mark(text(label,labelAt.x,labelAt.y,18,{align:"center",owner:e,position:labelAt.t,color:e.strokeColor}),"caption",...pair,order);
    },layout);
  }
  if (layout==="experiment") matrix();
  else if (layout==="timeline") durations();
  else graph();

  // Check both halves of every binding before the user gets a scene.
  for(const e of els) {
    requirePlan([e.x,e.y,e.width,e.height].every(v=>Number.isFinite(v) && Math.abs(v)<50000), "图稿过大，请按主题拆分。");
    for(const id of [e.containerId,e.startBinding?.elementId,e.endBinding?.elementId].filter(Boolean)){
      requirePlan(index.get(id)?.boundElements?.some(r=>r.id===e.id && r.type===e.type),"缺少图元绑定。");
    }
  }
  if(directed) tagDirector(els,roles,plan,focus,prefix,palette);
  const scene={type:"excalidraw",version:2,source:"https://excalidraw.com",elements:els,
    appState:{viewBackgroundColor:"#ffffff"},files:{}};
  return {scene,warnings:Array.from(warnings),type:EXPLAINER_NAMES[layout],roles};
}

// Enumerate orthogonal port routes, then score obstacles, occupied runs and labels.
// Lines come from the given edge list only. A row never implies a dependency.
function connectExplainer(edges,boxes,dx,dy,warnings,draw,layout,order="near") {
  let conflicts=0,crossings=0,bends=0;
  const obstacles=Array.from(boxes.values()).map(b=>({x:b.cx-b.w/2,y:b.cy-b.h/2,w:b.w,h:b.h}));
  const intersects=(a,b,t=0)=>a.x < b.x+b.w+t && b.x<a.x+a.w+t && a.y<b.y+b.h+t && b.y<a.y+a.h+t;
  const segment=([x,y],[u,v])=>({x:Math.min(x,u),y:Math.min(y,v),w:Math.abs(x-u),h:Math.abs(y-v)});
  const used=[], placed=[];
  const distance=e=>{
    const a=boxes.get(e.from).node,b=boxes.get(e.to).node;
    return Math.abs(a.column-b.column)+Math.abs(a.row-b.row);
  };
  function port(b,side,offset=0) {
    const v=side==="T"||side==="B", sideSign=side==="L"||side==="T"?-1:1;
    const span=(v?b.w:b.h)/2, depth=(v?b.h:b.w)/2;
    const u=Math.max(-span*.7,Math.min(span*.7,offset));
    const k=b.node.shape==="diamond"?1-Math.abs(u)/span:b.node.shape==="ellipse"?Math.sqrt(1-(u/span)**2):1;
    const d=(depth*k+6)*sideSign;
    return [b.cx+(v?u:d), b.cy+(v?d:u)];
  }
  const degree=new Map();
  for(const edge of edges) for(const id of [edge.from,edge.to]) degree.set(id,(degree.get(id)||0)+1);
  const priority=edge=>order==="hubs"?-degree.get(edge.from)-degree.get(edge.to):
    order==="far"?-distance(edge):distance(edge);
  for (const edge of edges.slice().sort((a,b)=>priority(a)-priority(b))) {
    const a=boxes.get(edge.from), b=boxes.get(edge.to);
    const sx=Math.sign(b.cx-a.cx), sy=Math.sign(b.cy-a.cy);
    const returning=layout==="flow" && (sx<0 || (!sx && sy<0));
    const ax=sx>0?"R":"L", bx=sx>0?"L":"R", ay=sy>0?"B":"T", by=sy>0?"T":"B";
    const label=wrapText(edge.label,18,Math.min(dx-24,180));
    const tw=label.length?Math.max(...label.map(s=>textWidth(s,18)))+14:0, th=label.length*22.5+9;
    let best;
    function candidate(vertices,extra=0) {
      const pts=[];
      for (const v of vertices){
        if(pts.length && v[0]===pts.at(-1)[0] && v[1]===pts.at(-1)[1]) continue;
        if(pts.length>1){
          const a=pts.at(-2), b=pts.at(-1);
          if ((a[0]===b[0] && v[0]===b[0]) || (a[1]===b[1] && v[1]===b[1])) pts.pop();
        }
        pts.push(v);
      }
      if (pts.length<2) return;
      const runs=pts.slice(1).map((p,i)=>segment(pts[i],p));
      const length=runs.reduce((sum,l)=>sum+l.w+l.h,0);
      let cost=extra+length+38*(runs.length-1), clash=false, cross=0;
      for(const run of runs) {
        if(obstacles.some(o=>intersects(run,o,3))) { cost+=1000000; clash=true; }
        if(placed.some(o=>intersects(run,o,6))) { cost+=100000; clash=true; }
        for(const l of used) if (intersects(run,l,5)) {
          if ((l.w===0)===(run.w===0)) { cost+=9000; clash=true; }
          else { cost+=130; cross++; }
        }
      }
      let labelAt=null;
      if (label.length) {
        let start=0;
        for(let i=0;i<runs.length;i++) {
          const run=runs[i], len=run.w+run.h;
          for(const f of [.5,.36,.64,.23,.77]) {
            const x=pts[i][0]+f*(pts[i+1][0]-pts[i][0]), y=pts[i][1]+f*(pts[i+1][1]-pts[i][1]);
            const rect={x:x-tw/2,y:y-th/2,w:tw,h:th};
            const t=(start+f*len)/length;
            const obstructed=placed.some(o=>intersects(rect,o,6)) || obstacles.some(o=>intersects(rect,o,4)) ||
                used.some(o=>intersects(rect,o,4)) || runs.some((o,j)=>j!==i && intersects(rect,o,3));
            const tight=Math.min(f,1-f)*len < (run.w?tw:th)/2+6;
            const score=(obstructed?100000:0)+(tight?1800:0)+80*Math.abs(t-.5)+20*Math.abs(f-.5);
            if (!labelAt || score<labelAt.score) labelAt={x,y,t,rect,score,obstructed};
          }
          start+=len;
        }
        cost+=labelAt.score;
        if (labelAt.obstructed) clash=true;
      }
      if(!best || cost<best.cost) best={pts,cost,runs,labelAt,clash,cross};
    }
    const samePair=edges.filter(e=>(e.from===edge.from&&e.to===edge.to)||(e.from===edge.to&&e.to===edge.from));
    const offset=(samePair.indexOf(edge)-(samePair.length-1)/2)*31;
    if(!sy) candidate([port(a,ax,offset),port(b,bx,offset)]);
    if(!sx) candidate([port(a,ay,offset*2.4),port(b,by,offset*2.4)]);
    if(sx && sy) {
      const u=port(a,ay,sx*a.w*.24), v=port(b,by);
      const l=port(a,ax), r=port(b,bx);
      const midY=(u[1]+v[1])/2, midX=(l[0]+r[0])/2;
      for(const off of [0,-24,24]) {
        candidate([u,[u[0],midY+off],[v[0],midY+off],v],Math.abs(off));
        candidate([l,[midX+off,l[1]],[midX+off,r[1]],r],Math.abs(off)+30);
      }
      const bottom=port(a,ay), top=port(b,by);
      candidate([l,[top[0],l[1]],top],layout==="architecture"?155:18);
      candidate([bottom,[bottom[0],r[1]],r],layout==="architecture"?155:18);
    }
    if (!sy || !sx || (best && best.clash)) {
      for(const sign of [-1,1]) {
        if (sx) {
          const s=sign===1?"B":"T", u=port(a,s), v=port(b,s);
          const level=(sign>0?Math.max:Math.min)(u[1],v[1])+sign*(dy/2-6);
          candidate([u,[u[0],level],[v[0],level],v],20);
        }
        if (sy) {
          const s=sign===1?"R":"L", u=port(a,s), v=port(b,s);
          const level=(sign>0?Math.max:Math.min)(u[0],v[0])+sign*(dx/2-6);
          candidate([u,[level,u[1]],[level,v[1]],v],26);
        }
      }
    }
    requirePlan(best,"未找到可用的连线，请试着拆分图稿。");
    if(best.clash) warnings.add("请检查拥挤的连线「"+a.node.label+" → "+b.node.label+"」，可调换行列或拆图。");
    else if(best.cross>0) warnings.add("有连线相交，请核对是否会误读为交接。");
    used.push(...best.runs);
    if(best.labelAt) placed.push(best.labelAt.rect);
    if(best.clash) conflicts++;
    crossings+=best.cross;
    bends+=best.runs.length-1;
    draw(best.pts,a,b,label,best.labelAt,returning);
  }
  return {conflicts,crossings,bends};
}

// The first path can occupy a channel needed by a later edge. Only if
// something overlaps, try two more orders of routing the SAME dependencies.
// Prefer fewer obstructions, then fewer crossings, then fewer turns.
function routeDirector(edges,boxes,dx,dy,warnings,draw,layout) {
  let best;
  for(const order of ["near","far","hubs"]) {
    const routes=[], notes=new Set();
    const {conflicts,crossings,bends}=connectExplainer(edges,boxes,dx,dy,notes,
      (...args)=>routes.push(args),layout,order);
    const score=[conflicts,crossings,bends];
    const firstDiff=best?score.findIndex((v,i)=>v!==best.score[i]):-1;
    if(!best || (firstDiff>=0 && score[firstDiff]<best.score[firstDiff])) best={score,routes,notes};
    if(!conflicts && !crossings) break;
  }
  for(const note of best.notes) warnings.add(note);
  for(const route of best.routes) draw(...route);
}

// Persist structural indices only. Never embed prompts, original IDs, chat
// messages, copies of labels, past revisions, file paths or attachments.
// The editor preserves customData on ordinary, fully editable elements.
function tagDirector(elements,roles,plan,focus,board,palette) {
  const positions=new Map(plan.nodes.map((n,i)=>[n.id,i]));
  const tags=new Map();
  for(const [key,id] of Object.entries(roles)) {
    const [,kind,...args]=JSON.parse(key);
    if(["node","label","bar","value"].includes(kind)) args[0]=positions.get(args[0]);
    if(["edge","caption"].includes(kind)) {
      args[0]=positions.get(args[0]); args[1]=positions.get(args[1]);
    }
    tags.set(id,[kind,...args]);
  }
  for(const el of elements) {
    const role=tags.get(el.id)||["decoration"];
    const tag={v:1,board,count:elements.length,role};
    if(role[0]==="title") {
      tag.layout=plan.layout;
      tag.palette=palette;
      tag.focus=positions.get(focus);
      tag.cells=plan.nodes.map(n=>[n.row,n.column,n.shape]);
    } else if(role[0]==="label" && plan.layout!=="timeline") {
      // Save the boundary, never the words. Restore from the visible caption.
      const n=plan.nodes[role[1]], lines=el.text.split("\n");
      let length=0, end=0;
      const needed=chars(n.label.replace(/\s/g,""));
      while(end<lines.length && length<needed) length+=chars(lines[end++].replace(/\s/g,""));
      tag.labelLines=end;
    }
    el.customData={excalidrawZDirector:JSON.stringify(tag)};
  }
}

// Only process an explicitly captured, complete selection. Trusted role keys
// are reconstructed from live IDs, text and bindings. Metadata cannot name
// an element elsewhere on the canvas, nor supply a single word to the model.
function restoreDirectorJSON(stamp) {
  const pairs=JSON.parse(stamp), tags=new Map(), ids=new Set(), roles=Object.create(null);
  const ensure=ok=>requirePlan(ok,"请完整框选同一张导演图，保留节点及其文字和连线。");
  ensure(Array.isArray(pairs) && pairs.length>0 && pairs.length<=512);
  let board, description;
  for(const [id,e] of pairs) {
    ensure(e && id===e.id && !ids.has(id) && !e.isDeleted && !e.locked && !e.fileId && !e.link &&
      ["text","rectangle","diamond","ellipse","line","arrow"].includes(e.type));
    ids.add(id);
    const raw=e.customData?.excalidrawZDirector;
    ensure(typeof raw==="string" && raw.length<=4096);
    const t=JSON.parse(raw);
    ensure(t.v===1 && t.count===pairs.length && typeof t.board==="string" && t.board.length<=64 &&
      Array.isArray(t.role) && t.role.length>=1 && t.role.length<=4);
    if(board===undefined) board=t.board;
    ensure(board===t.board);
    const [kind,...args]=t.role;
    ensure(typeof kind==="string" && args.every(i=>Number.isInteger(i)&&i>=0&&i<72));
    if(kind==="decoration") { ensure(!["arrow","diamond","ellipse"].includes(e.type)); continue; }
    const key=JSON.stringify(t.role);
    ensure(!tags.has(key));
    tags.set(key,{e,t});
    if(kind==="title") description=t;
  }
  const relations={flow:"sequence",architecture:"hierarchy",swimlane:"comparison",experiment:"matrix",timeline:"duration"};
  ensure(description && has(relations,description.layout) && has(EXPLAINER_THEMES,description.palette));
  const {cells,focus,layout,palette}=description;
  ensure(Array.isArray(cells) && cells.length>0 && cells.length<=48 &&
    Number.isInteger(focus) && focus>=0 && focus<cells.length);
  function take(kind,...args) {
    const key=JSON.stringify([kind,...args]), tag=tags.get(key);
    ensure(tag);
    tags.delete(key);
    const parts=args.slice();
    if(["node","label","bar","value"].includes(kind)) parts[0]="n"+parts[0];
    if(["edge","caption"].includes(kind)) {parts[0]="n"+parts[0];parts[1]="n"+parts[1];}
    roles[JSON.stringify([tag.e.type,kind,...parts])]=tag.e.id;
    return tag;
  }
  const visible=e=>{
    ensure(e.type==="text" && typeof e.text==="string" && e.text.length<=1024 && e.opacity!==0);
    return e.text.trim();
  };
  const title=visible(take("title").e), subtitle=visible(take("answer").e);
  ensure(take("cap").e.type==="line" && take("rule").e.type==="line");
  const shapes=new Map();
  const nodes=cells.map(([row,column,shape],i)=>{
    ensure(Number.isInteger(row)&&row>=0&&row<8&&Number.isInteger(column)&&column>=0&&column<6);
    const {e,t}=take("label",i);
    let label=visible(e),detail="";
    if(layout==="timeline") {
      detail=visible(take("value",i).e);
      if(tags.has(JSON.stringify(["bar",i]))) ensure(take("bar",i).e.type==="rectangle");
    } else {
      const box=take("node",i).e;
      ensure(box.id===e.containerId && box.type===(shape==="text"||layout==="experiment"?"rectangle":shape));
      ensure(Number.isInteger(t.labelLines)&&t.labelLines>=1&&t.labelLines<=100);
      const lines=label.split("\n");
      label=lines.slice(0,t.labelLines).join("\n");
      detail=lines.slice(t.labelLines).join("\n");
      shapes.set(box.id,"n"+i);
    }
    return {id:"n"+i,label,detail,shape,row,column,color:i===focus?"green":"gray"};
  });
  const rows=Math.max(...nodes.map(n=>n.row))+1, cols=Math.max(...nodes.map(n=>n.column))+1;
  const groups=[];
  if(layout==="architecture" || layout==="swimlane")
    for(let r=0;r<rows;r++) groups.push(visible(take("band",r).e));
  if(layout==="experiment")
    for(let c=0;c<cols;c++) groups.push(visible(take("header",c).e));
  const edges=[];
  for(const {t} of Array.from(tags.values())) {
    const [kind,a,b,ordinal]=t.role;
    if(kind!=="edge") continue;
    const arrow=take("edge",a,b,ordinal).e;
    const from=shapes.get(arrow.startBinding?.elementId),to=shapes.get(arrow.endBinding?.elementId);
    ensure(arrow.type==="arrow" && arrow.endArrowhead==="arrow" && !arrow.startArrowhead &&
           from==="n"+a && to==="n"+b);
    let label="";
    if(tags.has(JSON.stringify(["caption",a,b,ordinal]))) {
      const text=take("caption",a,b,ordinal).e;
      ensure(text.containerId===arrow.id);
      label=visible(text);
    }
    edges.push({from,to,label});
  }
  ensure(tags.size===0 && pairs.filter(([,e])=>e.type==="arrow").length===edges.length);
  const message="已读取选中的文字和连线，后续修改将按当前内容重新排版。";
  validateExplainer({title,subtitle,message,layout,groups,nodes,edges});
  const sections=Array.from({length:rows},(_,r)=>{
    const items=nodes.filter(n=>n.row===r).sort((a,b)=>a.column-b.column);
    const name=layout==="flow" ? (r===0?"主线":"分支 "+r) :
      layout==="experiment"||layout==="timeline" ? items[0].label.slice(0,50) : groups[r];
    return {name,nodes:items.map(({id,label,detail,shape})=>({id,label,detail,shape}))};
  });
  return JSON.stringify({plan:{title,subtitle,message,relation:relations[layout],focus:"n"+focus,
    headers:layout==="experiment"?groups:[],sections,edges},roles,palette});
}

// Pass JSON through function arguments, including when run in JavaScriptCore.
function renderExplainerJSON(planJSON, palette, prefix, focus) {
  const {scene,warnings,roles}=buildExplainer(JSON.parse(planJSON),{palette,prefix,focus});
  return JSON.stringify({elements:scene.elements,warnings,roles});
}
if (typeof module!=="undefined" && module.exports) {
  module.exports={buildExplainer,validateExplainer,renderExplainerJSON,restoreDirectorJSON};
}
