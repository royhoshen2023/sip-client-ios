const { chromium } = require('playwright'); const fs = require('fs');
(async () => { const b = await chromium.launch();
  for (const f of fs.readdirSync('.').filter(n => n.endsWith('.html')).sort()) {
    const [w,h] = {'6.9':[440,956],'6.5':[428,926],'6.3':[402,874],'6.1':[393,852]}[f.slice(0,3)];
    const p = await b.newPage({ viewport: { width: w, height: h }, deviceScaleFactor: 3 });
    await p.goto('file://' + process.cwd() + '/' + f);
    await p.screenshot({ path: f.replace('.html','.png') }); await p.close();
  }
  await b.close(); })();
