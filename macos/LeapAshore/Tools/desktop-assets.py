"""Collect the app owner's own icons, the privacy notice and public branding from the web tree."""
import json
from pathlib import Path
import re
import sys
import shutil

web = Path(sys.argv[1])
out = Path(sys.argv[2])
out.mkdir(exist_ok=True,parents=True)
shutil.copytree(web/'public/logos',out/'logos',dirs_exist_ok=True)
icons=out/'icons'
icons.mkdir(exist_ok=True)
source=(web/'components/shell/Icon.tsx').read_text().split('const ICONS = {',1)[1].split('} satisfies')[0]
for match in re.finditer(r'^  (\w+): (.*?),(?=\n(?:  (?:\w+:|//)|$))',source,flags=re.S|re.M):
    key,body=match.groups()
    svg=''.join(re.findall(r'<(?:circle|path|rect|polyline|line) [^>]+/>',body))
    if not svg: raise ValueError(key)
    svg=svg.replace('currentColor','#000000')
    (icons/(key+'.svg')).write_text('<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32" viewBox="0 0 16 16" fill="none" stroke="#000000" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">'+svg+'</svg>')
assert (icons/'overview.svg').exists() and (icons/'advisor.svg').exists()
for f in ['ProgramsFallback.json','SchoolsFallback.json']:
    shutil.copy(Path(__file__).resolve().parents[1]/'Desktop'/f,out/f)

# Compile the site's full notice. Keep tracing as a slot filled at display time.
import html
policy=(web/'app/privacy/page.tsx').read_text()
policy=re.sub(r'\{TRACING_STATE\[[^}]+\}', '@tracing@', policy)
def plain(source):
    return ' '.join(html.unescape(re.sub(r'<[^>]+>','',source)).split())
sections=[]
for section in re.findall(r'<section\b[^>]*>(.*?)</section>',policy,re.S):
    title=plain(re.search(r'<h2>(.+?)</h2>',section,re.S).group(1))
    rows=[]
    for kind,row in re.findall(r'<(p|li)>(.*?)</\1>',section,re.S):
        text=plain(row)
        text=text.replace('只存在你填写时用的那个浏览器里（浏览器的本地存储）','只保存在这台 Mac 的钥匙串中')
        text=text.replace('浏览器里的这一份','这台 Mac 上的这一份').replace('登录成功后，浏览器','登录成功后，客户端')
        text=text.replace('当前浏览器','这台 Mac').replace('浏览器把密钥','客户端把密钥').replace('「注销账号」','「删除账号」')
        if text:
            rows.append({'bullet':kind=='li','content':text})
    sections.append({'title':title,'rows':rows,'credit':'DataAttribution' in section})
assert len(sections)>=6 and '@tracing@' in str(sections)
(out/'Privacy.json').write_text(json.dumps(sections,ensure_ascii=False))
