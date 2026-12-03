const fs=require('fs');
const buf=fs.readFileSync('F:\\DeepSeek Harness\\resources\\app.asar');
function grab(name,before,after){
  const n=Buffer.from(name,'utf8'); let i=buf.indexOf(n);
  while(i!==-1){
    const t=buf.subarray(Math.max(0,i-before),Math.min(buf.length,i+after)).toString('utf8');
    if(/function |=>/.test(t)){ console.log('\n=== '+name+' @'+i+' ===\n'+t.replace(/[^\x20-\x7E\n]/g,'.')); return; }
    i=buf.indexOf(n,i+n.length);
  }
  console.log('\n=== '+name+' NOT FOUND(as code) ===');
}
grab('function workspaceWriteSid',300,1300);
grab('workspaceWriteSid =',100,700);
grab('function deriveSid',200,800);
