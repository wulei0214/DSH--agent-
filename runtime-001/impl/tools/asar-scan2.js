const fs=require('fs');
const buf=fs.readFileSync('F:\\DeepSeek Harness\\resources\\app.asar');
const needles=['grantWrite','SetNamedSecurityInfo','workspaceSid','mandatoryLabel','SetFileSecurity','AddAccessRule','FileSystemAccessRule'];
for(const nd of needles){
  const n=Buffer.from(nd,'utf8'); let i=0, hits=[];
  while((i=buf.indexOf(n,i))!==-1){ hits.push(i); i+=n.length; if(hits.length>40) break; }
  console.log(nd, 'hits=', hits.length);
  // print code-looking contexts (contain '=>' or 'function' nearby)
  let shown=0;
  for(const h of hits){
    const s=Math.max(0,h-260), e=Math.min(buf.length,h+320);
    const t=buf.subarray(s,e).toString('utf8');
    if(/=>|function |const |\.js/.test(t)){
      console.log('--- @'+h);
      console.log(t.replace(/[^\x20-\x7E\n]/g,'.'));
      if(++shown>=2) break;
    }
  }
}
