#!/usr/bin/env node
"use strict";
const fs=require("node:fs");
const path=require("node:path");
const crypto=require("node:crypto");
const {buildExplainer}=require("./board.js");

function escapeXml(s) {
  return String(s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&apos;"})[c]);
}
// A standalone proof for reviewing geometry. Only fixed SVG primitives are emitted.
function proof(scene, title) {
  const elements=scene.elements, points=[];
  for (const e of elements) {
    if(e.points) points.push(...e.points.map(([x,y])=>[e.x+x,e.y+y]));
    else points.push([e.x,e.y],[e.x+e.width,e.y+e.height]);
  }
  const xs=points.map(p=>p[0]), ys=points.map(p=>p[1]);
  const x=Math.floor(Math.min(...xs))-28, y=Math.floor(Math.min(...ys))-28;
  const w=Math.ceil(Math.max(...xs))-x+28, h=Math.ceil(Math.max(...ys))-y+28;
  const owners=new Map(elements.map(e=>[e.id,e]));
  const svg=['<svg xmlns="http://www.w3.org/2000/svg" width="'+w+'" height="'+h+'" viewBox="'+[x,y,w,h].join(" ")+'" role="img">',
    "<title>"+escapeXml(title)+"</title>",'<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" fill="white"/>'];
  for (const e of elements) {
    const {x,y,width:w,height:h,strokeColor:color,strokeWidth:z,backgroundColor:fill}=e;
    const attrs=' stroke="'+color+'" stroke-width="'+z+'" fill="'+fill+'"';
    if(e.type==="text") {
      const cx=e.textAlign==="center"?x+w/2:e.textAlign==="right"?x+w:x;
      const align={left:"start",center:"middle",right:"end"}[e.textAlign];
      if (owners.get(e.containerId)?.type==="arrow")
        svg.push('<rect x="'+(x-5)+'" y="'+(y-3)+'" width="'+(w+10)+'" height="'+(h+6)+'" fill="white"/>');
      e.text.split("\n").forEach((s,i)=>{
        const yy=y+e.fontSize*(.96+1.25*i);
        svg.push('<text x="'+cx+'" y="'+yy+'" text-anchor="'+align+'" font-family="PingFang SC, Microsoft YaHei, Arial, sans-serif" font-size="'+e.fontSize+'" fill="'+color+'">'+escapeXml(s)+'</text>');
      });
    } else if(e.type==="rectangle") {
      svg.push('<rect x="'+x+'" y="'+y+'" width="'+w+'" height="'+h+'" rx="'+(e.roundness?12:0)+'"'+attrs+'/>');
    } else if(e.type==="diamond") {
      svg.push('<polygon points="'+[[x+w/2,y],[x+w,y+h/2],[x+w/2,y+h],[x,y+h/2]].map(p=>p.join(",")).join(" ")+'"'+attrs+'/>');
    } else if(e.type==="ellipse") {
      svg.push('<ellipse cx="'+(x+w/2)+'" cy="'+(y+h/2)+'" rx="'+(w/2)+'" ry="'+(h/2)+'"'+attrs+'/>');
    } else if(e.points) {
      const pts=e.points.map(([a,b])=>[x+a,y+b]);
      svg.push('<polyline points="'+pts.map(p=>p.join(",")).join(" ")+'" stroke-linecap="round" stroke-linejoin="round"'+attrs+'/>');
      if (e.type==="arrow") {
        const [a,b]=pts.at(-1),[u,v]=pts.at(-2), angle=Math.atan2(b-v,a-u);
        const wing=k=>[a-13*Math.cos(angle+k),b-13*Math.sin(angle+k)];
        svg.push('<polyline points="'+[wing(-.48),[a,b],wing(.48)].map(p=>p.join(",")).join(" ")+'"'+attrs+'/>');
      }
    }
  }
  svg.push("</svg>");
  return svg.join("\n")+"\n";
}
function main(args) {
  if(args.length<2 || args.length>3 || !args[1].endsWith(".excalidraw"))
    throw new Error("用法  node scripts/draw.cjs 主题.plan.json 主题.excalidraw [studio|lagoon|clay|monochrome]");
  const [input,output,palette="studio"]=args;
  const svg=output.slice(0,-".excalidraw".length)+".svg";
  if(fs.existsSync(output)||fs.existsSync(svg)) throw new Error("文件已存在。请换用新文件名。");
  if(!fs.statSync(input).isFile()||fs.statSync(input).size>128000) throw new Error("图稿须为不超过 128000 字节的普通文件。");
  const plan=JSON.parse(fs.readFileSync(input,"utf8").replace(/^\uFEFF/,""));
  const {scene,warnings,type}=buildExplainer(plan,{prefix:crypto.randomUUID(),palette});
  const doc=JSON.stringify(scene,null,2)+"\n", preview=proof(scene,plan.title);
  fs.writeFileSync(output,doc,{flag:"wx"});
  fs.writeFileSync(svg,preview,{flag:"wx"});
  console.log(JSON.stringify({type,nodes:plan.nodes.length,edges:plan.edges.length,elements:scene.elements.length,
    output:path.resolve(output),preview:path.resolve(svg),warnings},null,2));
}
if(require.main===module) {
  try { main(process.argv.slice(2)); }
  catch(e) { console.error(e.message); process.exitCode=1; }
}
module.exports={proof};
