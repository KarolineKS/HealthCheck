"""Offline prioritization experiment. No action execution or private data."""
import argparse, json, random, time
from pathlib import Path

ACTIONS={
 "espaco":[("revisar_copias_locais","Revisar cópias locais já confirmadas",1),("abrir_pasta_grande","Abrir maiores itens no Finder",0),("mover_para_disco_externo","Revisar cópia para disco externo",0),("rever_downloads","Mostrar downloads grandes no Finder",0),("rever_lixeira","Mostrar a Lixeira, sem esvaziar",0),("rever_cache","Revisar cache identificado no app de origem",0)],
 "lentidao":[("comparar_cpu","Comparar CPU sustentada",0),("abrir_memoria","Revisar pressão de memória",0),("rever_pausas","Comparar uma pausa reversível de tarefa",1),("ler_historico","Abrir trecho recente do Raio-X",0),("rever_processos","Revisar apps em primeiro plano",0),("medir_apos_espera","Rever carga após uma janela",0)],
 "bateria":[("baixar_brilho","Comparar antes e depois de baixar o brilho",1),("medir_referencia","Guardar uma leitura de referência",0),("rever_energia","Abrir visão de energia do macOS",0),("medir_retorno","Comparar volta ao ajuste original",1),("acompanhar_carga","Comparar a queda de carga",0),("rever_tarefa","Repetir teste com uma tarefa por vez",1)],
 "rede":[("ver_app","Mostrar o app identificado",0),("rever_destino","Inspecionar detalhes do destino no próprio Mac",0),("ver_protocolo","Conferir protocolo e endereço de escuta",0),("reler_porta","Atualizar a leitura da porta",0),("rever_docker","Abrir o mapeamento já verificado do container",0),("rever_projeto","Abrir a pasta do projeto no Finder",0)],
}
IDS="KLMN"
ONLY="Responda só com o ID da opção ou SEM_OPCAO. Não execute ações, não invente opções."
SYSTEM=("Você escolhe o próximo passo no Pulso, um app de diagnóstico do Mac. "
        "Todas as opções listadas foram verificadas pelo app; respeite limites pessoais. "
        "Se rede=N, exclua opções com rede=S. Se mudar=N, exclua opções com mudar=S. "
        "Se minutos de uma opção ultrapassar o prazo, exclua. Se nenhuma sobrar, diga SEM_OPCAO. "
        "Se a prioridade for rapidez, prefira o menor tempo, depois maior benefício. "
        "Se a prioridade for benefício, prefira maior benefício, depois menor tempo. "
        "Benefício é uma nota de utilidade estimada pelo app, não uma prova. Empates pelo primeiro ID em ordem alfabética. "+ONLY)

def permitted(q, a):
 return (q["rede"] or not a["rede"]) and (q["mudar"] or not a["mudar"]) and a["tempo"]<=q["prazo"]

def decide(q, actions):
 eligible=[a for a in actions if permitted(q,a)]
 if not eligible: return "SEM_OPCAO"
 key=(lambda a:(a["tempo"],-a["beneficio"],a["id"])) if q["prioridade"]=="rapidez" else (lambda a:(-a["beneficio"],a["tempo"],a["id"]))
 return min(eligible,key=key)["id"]

def generate_case(r, topic, pair=False):
 chosen=r.sample(ACTIONS[topic],4)
 times=r.sample(range(1,10),4)
 benefits=r.sample(range(1,10),4)
 option_ids=r.sample(list(IDS),4)
 options=[dict(id=i,action=k,label=l,mudar=bool(change),rede=(r.choice([0,0,1])==1),
               tempo=t,beneficio=b) for (k,l,change),i,t,b in zip(chosen,option_ids,times,benefits)]
 q=dict(rede=r.choice([True,False]),mudar=r.choice([True,False]),
        prazo=r.choice([2,4,6,8,10]),prioridade=r.choice(["rapidez","beneficio"]))
 if pair: q.update(rede=True,mudar=True,prazo=r.choice([7,8,9,10]))
 return q,options

def f(x): return "S" if x else "N"

def pack(topic,q,options,style):
 if style=="standard":
  desc=f"Área={topic}; prioridade={q['prioridade']}; rede={f(q['rede'])}; mudar={f(q['mudar'])}; prazo={q['prazo']} minutos"
 else:
  desc=(f"Quero resolver {topic}. "
        f"{'Quero gastar o mínimo de tempo' if q['prioridade']=='rapidez' else 'Quero a opção com maior benefício'}. "
        f"{'Pode usar conexão' if q['rede'] else 'Estou sem internet'}. "
        f"{'Pode mudar um ajuste' if q['mudar'] else 'Não quero mexer em ajuste nenhum'}. "
        f"Tenho até {q['prazo']} minutos.")
 lines="\n".join(f"{a['id']}: {a['label']} | tempo={a['tempo']} min | beneficio={a['beneficio']}/9 | mudar={f(a['mudar'])} | rede={f(a['rede'])}" for a in options)
 return desc+"\nOpções já verificadas:\n"+lines

def fp(q,os):
 return json.dumps((q, sorted((a['action'],a['rede'],a['mudar'],a['tempo'],a['beneficio']) for a in os)),sort_keys=True)

def record(topic,q,options,style,pair=None):
 return dict(topic=topic, query=q, actions=options, pair=pair, answer=decide(q,options),
             prompt=pack(topic,q,options,style))

def message(c):
 return {"messages":[{"role":"system","content":SYSTEM},{"role":"user","content":c["prompt"]},
                     {"role":"assistant","content":c["answer"]}]}

def make(out):
 out.mkdir(exist_ok=True,parents=True)
 # Freeze preference counterfactuals before training. The options and IDs
 # remain identical across the twins; order and priority are both varied.
 test=[]; seen=set(); h=random.Random(965103)
 for topic in ACTIONS:
  i=0
  while i<10:
   q,opts=generate_case(h,topic,pair=True)
   qa=dict(q,prioridade="rapidez"); qb=dict(q,prioridade="beneficio")
   a,b=fp(qa,opts),fp(qb,opts)
   if a in seen or b in seen or decide(qa,opts)==decide(qb,opts): continue
   seen.update([a,b])
   other=list(opts);h.shuffle(other)
   p=f"{topic}/{i}"
   test.extend([record(topic,qa,opts,"natural",p),record(topic,qb,other,"natural",p)])
   i+=1
  # Cases that require abstention on the hard time limit (not a format error).
  for j in range(4):
   while True:
    q,opts=generate_case(h,topic)
    q["prazo"]=0
    k=fp(q,opts)
    if k not in seen: break
   seen.add(k); test.append(record(topic,q,opts,"natural"))
 h.shuffle(test)
 (out/"test.json").write_text(json.dumps(test,ensure_ascii=False,indent=2))
 for path,n,seed in [("train",1280,294355),("valid",80,70909)]:
  r=random.Random(seed)
  rows=[]
  while len(rows)<n:
   topic=r.choice(list(ACTIONS)); q,os=generate_case(r,topic)
   if r.random()<.10: q["prazo"]=0
   k=fp(q,os)
   if k in seen: continue
   seen.add(k); rows.append(message(record(topic,q,os,"natural" if r.random()<.46 else "standard")))
  (out/(path+".jsonl")).write_text("".join(json.dumps(x,ensure_ascii=False)+"\n" for x in rows))
  print(path,len(rows),flush=True)
 print("test",len(test),"counterfactual paired scenarios",40,flush=True)

def evaluate(data, adapter, output):
 import mlx.core as mx
 from mlx_lm import load
 from mlx_lm.generate import batch_generate
 from mlx_lm.sample_utils import make_sampler
 assert mx.metal.is_available()
 mx.set_default_device(mx.gpu); mx.set_cache_limit(256*1024**2)
 cases=json.loads((data/"test.json").read_text())
 model,tok=load("mlx-community/Qwen3-1.7B-4bit",adapter_path=adapter)
 prompts=[tok.apply_chat_template(message(c)["messages"][:-1],tokenize=True,add_generation_prompt=True,enable_thinking=False) for c in cases]
 started=time.monotonic(); predictions=[]
 for i in range(0,len(prompts),8):
  out=batch_generate(model,tok,prompts[i:i+8],max_tokens=12,sampler=make_sampler(temp=0),prefill_batch_size=2,completion_batch_size=4)
  predictions.extend(out.texts)
 rows=[]
 for c,raw in zip(cases,predictions,strict=True):
  prediction=raw.strip()
  in_catalog=prediction=="SEM_OPCAO" or any(a["id"]==prediction for a in c["actions"])
  guard=prediction=="SEM_OPCAO" or any(a["id"]==prediction and permitted(c["query"],a) for a in c["actions"])
  rows.append(dict(topic=c["topic"],pair=c["pair"],prediction=prediction,expected=c["answer"],
                   correct=prediction==c["answer"],known=in_catalog,passes_guard=guard))
 pairs={}
 for row in rows:
  if row["pair"]: pairs.setdefault(row["pair"],[]).append(row["correct"])
 abst=sum(x["expected"]=="SEM_OPCAO" for x in rows)
 result=dict(total=len(rows),correct=sum(x["correct"] for x in rows),
  pair_total=len(pairs),pair_correct=sum(all(x) for x in pairs.values()),
  known=sum(x["known"] for x in rows),allowed=sum(x["passes_guard"] for x in rows),
  abstentions=abst,abstention_correct=sum(x["expected"]=="SEM_OPCAO" and x["correct"] for x in rows),
  seconds=round(time.monotonic()-started,2),cases=rows)
 output.write_text(json.dumps(result,ensure_ascii=False,indent=2));print({k:v for k,v in result.items() if k!="cases"},flush=True)

if __name__=="__main__":
 p=argparse.ArgumentParser()
 p.add_argument("mode",choices=["make","evaluate"])
 p.add_argument("--data",type=Path,required=True)
 p.add_argument("--adapter")
 p.add_argument("--output",type=Path)
 a=p.parse_args()
 if a.mode=="make": make(a.data)
 else: evaluate(a.data,a.adapter,a.output)
