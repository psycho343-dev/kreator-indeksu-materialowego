import {norm,match,extract} from './core.mjs';
const weights={manufacturer:20,mpn:30,model:15,resolution:10,diagonal:10,panel:5,refresh:5,ports:5};
function grams(x){const t='  '+norm(x)+' ';return new Set(Array.from({length:t.length-2},(_,i)=>t.slice(i,i+3)))}
export function similarity(a,b){const x=grams(a),y=grams(b);return 2*[...x].filter(k=>y.has(k)).length/(x.size+y.size||1)}
export function score(a,b){let points=0,coverage=0;for(const [k,w] of Object.entries(weights)){const x=a.values[k],y=b.values[k];if(x==null||y==null||x===''||y==='')continue;coverage+=w;points+=w*(['manufacturer','model'].includes(k)?similarity(x,y):norm(x)===norm(y)?1:0)}return {score:Math.round(points),coverage,hard:match(a,b)}}
export function compare(a,b){return [...new Set([...Object.keys(a.values),...Object.keys(b.values)])].map(k=>({key:k,a:a.values[k],b:b.values[k],status:a.values[k]==null||b.values[k]==null?'brak':norm(a.values[k])===norm(b.values[k])?'zgodne':'rozne'}))}
export function extractEvidence(s,text){return Object.entries(extract(s,text)).map(([key,value])=>({key,value,source:text.slice(0,1000),status:'do potwierdzenia'}))}
export function validateGuide(g){const keys=new Set();for(const f of g.fields){if(!/^[a-z][a-z0-9_]*$/.test(f.key)||keys.has(f.key)||!f.label||!['text','number','enum','multi','gtin'].includes(f.type))throw Error('Niepoprawna cecha');if(f.when&&!keys.has(f.when.key))throw Error('Warunek musi wskazywac wczesniejsza ceche');if(f.type==='number'&&(!Number.isFinite(f.min)||!Number.isFinite(f.max)||f.min>f.max))throw Error('Zakres');keys.add(f.key)}return true}
