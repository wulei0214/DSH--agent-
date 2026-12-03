const fs=require('fs');
const buf=fs.readFileSync('F:\\DeepSeek Harness\\resources\\app.asar');
function show(nd,before,after,max){
  const n=Buffer.from(nd,'utf8'); let i=0,hits=[];
  while((i=buf.indexOf(n,i))!==-1){hits.push(i);i+=n.length;if(hits.length>30)break;}
  console.log('\n###',nd,'hits',hits.length);
  let k=0;
  for(const h of hits){
    const t=buf.subarray(Math.max(0,h-before),Math.min(buf.length,h+after)).toString('utf8');
    if(/function |=>/.test(t)){ console.log('--@'+h+'\n'+t.replace(/[^\x20-\x7E\n]/g,'.')); if(++k>=max)break; }
  }
}
show('function readCurrentSecurity',120,1100,1);
show('SACL_SECURITY_INFORMATION',300,300,2);
show('derives',200,500,1);
show('capability SID',200,600,2);
