"""Compile scripts as text without executing any application code."""
from html.parser import HTMLParser
import re
from collections import Counter
import subprocess

class Scripts(HTMLParser):
 def __init__(self):
  super().__init__()
  self.mode=None
  self.items=[]
 def handle_starttag(self,tag,attrs):
  if tag!='script': return
  attrs=dict(attrs)
  kind=(attrs.get('type') or '').lower().split(';')[0].strip()
  if 'src' not in attrs and kind in ('','text/javascript','application/javascript','module'):
   self.mode='module' if kind=='module' else 'commonjs'
 def handle_endtag(self,tag):
  if tag=='script': self.mode=None
 def handle_data(self,data):
  if self.mode and data.strip(): self.items.append((self.mode,data))

def validate(base,manifest,overlay):
 count=0
 for entry in manifest:
  path=base/entry['repository']/entry['path']
  content=path.read_text(encoding='utf-8-sig')
  pins=lambda text: Counter(re.findall(r"[\w.-]+[.]js[?]v=(?:20261227-|inventory-v2-)[\w.-]+",text))
  expected=pins((overlay/path.relative_to(base)).read_text())
  if expected-pins(content): raise ValueError(("Missing candidate script references",path,expected-pins(content)))
  if path.suffix=='.html':
   parser=Scripts()
   parser.feed(content)
   parser.close()
   items=parser.items
  else:
   assert path.suffix=='.js'
   items=[('commonjs',content)]
  for index,(kind,data) in enumerate(items):
   result=subprocess.run(['node','--check','--input-type='+kind],input=data,text=True,capture_output=True)
   if result.returncode:
    reasons=[line for line in result.stderr.splitlines() if 'SyntaxError:' in line or line.startswith('[stdin]')]
    raise ValueError((str(path.relative_to(base)),index,reasons))
   count+=1
 print('PASS syntax',count,'scripts')
