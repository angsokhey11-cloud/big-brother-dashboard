"""Compare all actual disassembled DEX classes, allowing only reviewed MIME methods."""
import pathlib,re,sys,difflib
old,new=map(pathlib.Path,sys.argv[1:3])
a={str(x.relative_to(old)):x for x in old.rglob('*.smali')}
b={str(x.relative_to(new)):x for x in new.rglob('*.smali')}
assert a.keys()==b.keys(), ('class set changed',set(a)^set(b))
target='com/bigbrother/online/BBNativeFileActions.smali'
assert target in a
# Debug line numbers may shift in this file. No other method or class may change.
def norm(text):
 return '\n'.join(l for l in text.splitlines() if not re.match(r'^\s*\.line\s+\d+\s*$',l))
def methods(t):
 d={m.group(1).split()[-1]:m.group(0) for m in re.finditer(r'^\.method\s+([^\n]+)\n.*?^\.end method$',t,re.M|re.S)}
 return d
changed=[]
for n in sorted(a):
 x,y=norm(a[n].read_text()),norm(b[n].read_text())
 if x==y:continue
 changed.append(n)
 if n!=target:
  print('UNAPPROVED CLASS',n);print('\n'.join(list(difflib.unified_diff(x.splitlines(),y.splitlines()))[:40]));raise SystemExit(1)
 am,bm=methods(x),methods(y)
 assert am.keys()==bm.keys(),'method set changed'
 different={k for k in am if am[k]!=bm[k]}
 print('Native changed methods:',sorted(different))
 assert different=={'supportedMime(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;','safeName(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;'},different
 for k in different:
  assert 'text/csv' in bm[k] and 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' in bm[k]
 # Class definitions and fields (outside methods) remain exactly unchanged.
 strip=lambda s:re.sub(r'^\.method\s+[^\n]+\n.*?^\.end method$','',s,flags=re.M|re.S)
 assert strip(x)==strip(y),'Unexpected class member delta'
assert changed==[target],changed
print('PASS every class and every other method unchanged; only MIME and safe filename methods changed')
