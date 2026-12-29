"""Run from the repository root with PyYAML. Stub signing and inspect the generated project."""
import pathlib, subprocess, yaml, tempfile, shutil, re, os, json, xml.etree.ElementTree as ET
P=pathlib.Path
def workflow(data): return yaml.safe_load(data)['workflows']['photoswipe-ios']
w=workflow(P('codemagic.yaml').read_text())
old=workflow(subprocess.check_output(['git','show',os.environ.get('BASE_REF','origin/main')+':codemagic.yaml']))
for k in ['environment','publishing','triggering','integrations','artifacts']: assert w[k]==old[k]
assert w['scripts'][1]==old['scripts'][1]
for script in w['scripts']: subprocess.run(['bash','-n'],input=script['script'],text=True,check=True)
with tempfile.TemporaryDirectory() as d:
 for f in [*P('.').glob('*.swift'),P('AppIcon.png')]:shutil.copy(f,d)
 for i in [10,11]:
  subprocess.run(['bash','-c','function xcode-project { test "$1" = use-profiles; }\n'+w['scripts'][0]['script']],cwd=d,env=dict(os.environ,PROJECT_BUILD_NUMBER=str(i)),check=True)
  pbx=P(d,'SwipeClean.xcodeproj/project.pbxproj').read_text()
  for setting in ['MARKETING_VERSION = 2.0;',f'CURRENT_PROJECT_VERSION = {i+1};','PRODUCT_BUNDLE_IDENTIFIER = Com.Cusack.photoswipe;']:assert pbx.count(setting)==2
  ids=re.findall(r'^\s*(A\w{23}) = \{isa',pbx,re.M)
  assert len(set(ids))==len(ids)
  sources=next(l for l in pbx.splitlines() if 'PBXSourcesBuildPhase' in l)
  for f in P('.').glob('*.swift'):
   ref=next(l.strip()[:24] for l in pbx.splitlines() if f'path = {f};' in l)
   obj=next(l.strip()[:24] for l in pbx.splitlines() if 'fileRef = '+ref in l)
   assert obj in sources and P(d,'SwipeClean',f).read_bytes()==f.read_bytes()
  for f in P(d).rglob('*.json'):json.loads(f.read_text())
  ET.parse(next(P(d).rglob('*.xcscheme')))
print("Workflow and generated target checks passed")
