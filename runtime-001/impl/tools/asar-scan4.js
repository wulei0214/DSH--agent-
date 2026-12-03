const fs=require('fs');
const buf=fs.readFileSync('F:\\DeepSeek Harness\\resources\\app.asar');
function find(nd,before,after,max,needCode){
  const n=Buffer.from(nd,'utf8'); let i=0,hits=[];
  while((i=buf.indexOf(n,i))!==-1){hits.push(i);i+=n.length;if(hits.length>40)break;}
  console.log('\n###',nd,'hits',hits.length);
  let k=0;
  for(const h of hits){
    const t=buf.subarray(Math.max(0,h-before),Math.min(buf.length,h+after)).toString('utf8');
    if(!needCode || /function |=>|const /.test(t)){ console.log('--@'+h+'\n'+t.replace(/[^\x20-\x7E\n]/g,'.')); if(++k>=max)break; }
  }
}
find('S-1-4',150,450,3,false);
find('capabilitySid',200,500,2,true);
find('workspace SID',200,500,2,false);
