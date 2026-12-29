"""Refresh the launch shelf from recent Russian MangaDex releases. No page content is archived."""
import json, requests, time
from pathlib import Path
out=Path(__file__).resolve().parents[1]/'Inkfinity/Resources/shelf.json'
def api(route, **params):
    time.sleep(.45)
    r=requests.get("https://api.mangadex.org/"+route,params=params,timeout=18)
    r.raise_for_status()
    return r.json()['data']
previous={b['id']:b for b in json.loads(out.read_bytes())} if out.exists() else {}
books=[]
for lang in ['ko','ja']:
    feed=api("chapter",**{'translatedLanguage[]':'ru','originalLanguage[]':lang,'limit':100,'order[publishAt]':'desc','contentRating[]':'safe','includeExternalUrl':0})
    titles={}
    for c in feed:
        m=next((x for x in c['relationships'] if x['type']=='manga'),None)
        if m and c['attributes']['pages'] and m['id'] not in titles: titles[m['id']]=c
    for m in api("manga",**{'ids[]':list(titles)[:30],'includes[]':'cover_art','limit':30,'contentRating[]':'safe','order[followedCount]':'desc'}):
        a=m['attributes'];c=titles[m['id']]['attributes']
        file=next((i['attributes']['fileName'] for i in m['relationships'] if i['type']=='cover_art' and i.get('attributes')),None)
        if not file or a['originalLanguage']!=lang:continue
        names=a['title']
        names2={k:v for row in a['altTitles'] for k,v in row.items()}
        name=names.get('en') or names2.get('en') or next(iter(names.values()))
        books.append(dict(id=m['id'],title=name,alias=names.get('ru') or names2.get('ru') or previous.get(m['id'],{}).get('alias',''),kind='Manhwa' if lang=='ko' else 'Manga',
            cover=f"https://uploads.mangadex.org/covers/{m['id']}/{file}.512.jpg",
            synopsis=(a['description'].get('en') or a['description'].get('ru') or '').split('---')[0][:750].strip(),
            synopsisRU=previous.get(m['id'],{}).get('synopsisRU') or (a['description'].get('ru') or '').split('---')[0][:750].strip(),
            genres=[g['attributes']['name']['en'] for g in a['tags'] if g['attributes']['group']=='genre'][:3],
            latest=c['chapter'] or 'One-shot', updated=c['publishAt']))
if len(books)<6: raise ValueError('Insufficient releases')
out.write_text(json.dumps(books,ensure_ascii=False,indent=2),encoding='utf8')
for i,b in enumerate(books):print(i,b['kind'],b['title'][:45])
