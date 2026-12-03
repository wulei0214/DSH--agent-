const fs=require('fs'),z=require('zlib');
const b=fs.readFileSync(process.argv[2]);
const magic=Buffer.from([0x28,0xb5,0x2f,0xfd]);
let offs=[],i=0;
while((i=b.indexOf(magic,i))!==-1){offs.push(i);i+=4;}
console.log('frames',offs.length);
let out=[];
for(let k=0;k<offs.length;k++){
  const end=k+1<offs.length?offs[k+1]:b.length;
  try{ out.push(z.zstdDecompressSync(b.subarray(offs[k],end))); }
  catch(e){ console.log('framefail',k,offs[k],e.message); break; }
}
const buf=Buffer.concat(out);
console.log('outbytes',buf.length);
fs.writeFileSync(process.argv[3],buf);
console.log(buf.subarray(0,200).toString('utf8'));
