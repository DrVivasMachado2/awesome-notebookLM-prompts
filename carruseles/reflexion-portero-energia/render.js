const {chromium}=require('playwright');const fs=require('fs');
(async()=>{const b=await chromium.launch();const p=await b.newPage({viewport:{width:1080,height:1350},deviceScaleFactor:2});
for(const [h,o] of JSON.parse(fs.readFileSync('jobs.json'))){await p.goto('file://'+h);await p.evaluate(()=>document.fonts.ready);await p.screenshot({path:o});fs.unlinkSync(h);}
await b.close();console.log('ok')})();
