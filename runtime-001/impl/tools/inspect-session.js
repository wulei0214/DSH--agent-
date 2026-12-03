const fs=require('fs'),z=require('zlib');
const b=fs.readFileSync(process.argv[2]);
const m=Buffer.from([0x28,0xb5,0x2f,0xfd]);
let o=[],i=0; while((i=b.indexOf(m,i))!==-1){o.push(i);i+=4}
let out=[]; for(let k=0;k<o.length;k++){const e=k+1<o.length?o[k+1]:b.length; out.push(z.zstdDecompressSync(b.subarray(o[k],e)))}
const L=Buffer.concat(out).toString('utf8').split(/\r?\n/).filter(Boolean);
let sess=null, perms=[], msgs=[], tools=0, ids=null, hdr=null;
for(const s of L){ let j; try{j=JSON.parse(s)}catch(e){continue}
  if(j.type==='session'&&!sess) sess=j;
  if(j.type==='request/header'&&!hdr) hdr=j;
  if(['permission/preset','sandbox/mode','approval/policy'].includes(j.type)) perms.push(j.type+'='+JSON.stringify(j.data));
  if(j.type==='tool/call') tools++;
  if(j.type==='user/message'||j.type==='system/message'){
    const c=j.data&&j.data.message?j.data.message.content:(j.data&&j.data.content);
    const t=Array.isArray(c)?c.map(x=>x.text||'').join(''):String(c||'');
    msgs.push(j.type+':len'+t.length+': '+t.slice(0,60).replace(/\n/g,' '));
  }
}
console.log('sess:',JSON.stringify({id:sess&&sess.id,preset:sess&&sess.agentPreset,depth:sess&&sess.delegationDepth,cwd:sess&&sess.cwd,parent:sess&&sess.parentSessionId}));
console.log('perms:',perms.join(' | '));
console.log('toolCalls:',tools);
console.log('tools:',hdr?(hdr.data.header.tools||[]).length:0);
console.log('msgs:'); msgs.forEach(x=>console.log('  '+x));
