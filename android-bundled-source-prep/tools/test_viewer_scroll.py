"""Check the shipped mobile styles and viewer table headings with synthetic rows."""
import pathlib, re, subprocess, sys, tempfile
root = pathlib.Path(sys.argv[1])
js = (root / "batch-v2-page.js").read_text()
html = (root / "batch-mobile.html").read_text()
styles = re.findall(r'<style>(.*?)</style>', html, re.S)
assert '.card>.tablewrap' in styles[0]  # removed by the viewer
css = styles[1] + js.split('style.textContent=`')[1].split('`;')[0]
with tempfile.TemporaryDirectory() as tmp:
    page = pathlib.Path(tmp) / 'test.html'
    for name, col in [('viewer-items', 2), ('viewer-invoices', 4)]:
        start = '<table class="' + name + '">'
        head = js.split(start)[1].split('<tbody>')[0]
        row = '<tr>' + '<td>Example name</td>' * head.count('</th>') + '</tr>'
        page.write_text('<!doctype html><style>' + css + '</style><div class="section"><div class="tablewrap"><table class="' + name + '" style="min-width:1400px">' + head + '<tbody>' + row*18 + """</tbody></table></div></div>
        <script>
        const t = document.querySelector('.tablewrap');
        for (const width of [320,390,820]) {
          t.style.width=width+'px';
          t.scrollLeft=1200;
          if(t.scrollLeft<400) throw Error('no horizontal scroll');
          for(const k of ['td','th']){
            const c=t.querySelector(k+':nth-child("""+str(col)+""")');
            if(Math.abs(c.getBoundingClientRect().left-t.getBoundingClientRect().left)>4) throw Error(k);
          }
        }
        document.body.dataset.passed='yes';
        </script>""")
        result = subprocess.check_output(['google-chrome','--headless','--disable-gpu','--dump-dom',page.as_uri()],text=True,timeout=45)
        assert 'data-passed="yes"' in result, name
        print('PASS',name,'320, 390, 820px')
