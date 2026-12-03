const fs=require('fs'),z=require('zlib');
const b=fs.readFileSync(process.argv[2]);
const m=Buffer.from([0x28,0xb5,0x2f,0xfd]);
let o=[],i=0; while((i=b.indexOf(m,i))!==-1){o.push(i);i+=4}
let out=[]; for(let k=0;k<o.length;k++){const e=k+1<o.length?o[k+1]:b.length; out.push(z.zstdDecompressSync(b.subarray(o[k],e)))}
const L=Buffer.concat(out).toString('utf8').split(/\r?\n/).filter(Boolean);
let headers=[], team=[], sess=null, perm=[];
for(const s of L){ let j; try{j=JSON.parse(s)}catch(e){continue}
  if(j.type==='session'&&!sess) sess=j;
  if(j.type==='request/header') headers.push(j);
  if(j.type==='team/mode') team.push(j.data);
  if(['permission/preset','sandbox/mode','approval/policy'].includes(j.type)) perm.push(j.type+'='+JSON.stringify(j.data));
}
const last=headers[headers.length-1];
const t=(last.data.header.tools||[]).map(x=>x.name).sort();
console.log('headerCount:',headers.length);
console.log('lastToolCount:',t.length);
console.log('hasSubagent:',t.filter(n=>/subagent/i.test(n)));
console.log('hasWorktree:',t.filter(n=>/worktree/i.test(n)));
console.log('teamTools:',t.filter(n=>/^team_/.test(n)));
console.log('agentTools:',t.filter(n=>/agent|workflow/i.test(n)));
console.log('team/mode events:',JSON.stringify(team));
console.log('permission events:',perm.join(' | '));
