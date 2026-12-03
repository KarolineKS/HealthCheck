"""Pulso v4: balanced synthetic SFT, factual counterfactuals, and a strict evidence gate."""
import argparse, hashlib, json, random, time
from pathlib import Path
from triage_v2 import TASKS, HOLDOUT as V2, data_fields, messages, expected, evaluate
from triage_v3 import V3_TEST as V3, FORMAT, hard

# Author independent benchmark as context-preserving pairs BEFORE sampling train.
# Each pair changes a decisive field, using different distractor schemas from train.
PAIRS = [
 ("cpu",{"cpu_percent":85,"ram_percent":96,"referencia":"tarefa_nova","cpu_continua_s":14}, "aguardar_cpu", {"cpu_continua_s":15},"aferir_cpu"),
 ("cpu",{"cpu_percent":93,"cpu_continua_s":15,"amostra_idade_s":1,"reservado":True},"aferir_cpu",{"cpu_continua_s":4},"aguardar_cpu"),
 ("cpu",{"cpu_percent":94,"cpu_continua_s":35,"amostra_idade_s":120,"leituras_atuais":None,"janela_exibida":"antiga"},"sem_dados",{"amostra_idade_s":1,"leituras_atuais":True},"aferir_cpu"),
 ("cpu",{"cpu_percent":87,"cpu_continua_s":3,"disco_livre_gb":0.2,"pressao_memoria":"critica","amostra_idade_s":2},"aguardar_cpu",{"cpu_continua_s":16},"aferir_cpu"),
 ("memoria",{"ram_percent":98,"swap_gb":14,"pressao_memoria":"normal","atualizada":True},"aguardar_ram",{"pressao_memoria":"alta","pressao_continua_s":25},"aferir_ram"),
 ("memoria",{"ram_percent":91,"swap_gb":8,"pressao_memoria":None,"origem_pressao":"sem_sensor"},"sem_dados",{"pressao_memoria":"normal","origem_pressao":"macos"},"aguardar_ram"),
 ("memoria",{"ram_percent":63,"swap_gb":0,"pressao_memoria":"critica","pressao_continua_s":28,"docker_alocado_gb":97},"aferir_ram",{"pressao_memoria":"normal"},"aguardar_ram"),
 ("memoria",{"ram_percent":85,"swap_gb":17,"pressao_memoria":None,"disco_livre_gb":1.7,"janela_min":5},"sem_dados",{"pressao_memoria":"alta","pressao_continua_s":24},"aferir_ram"),
 ("bateria",{"fonte":"externa","descarga_w":8.8,"carga_percent":25,"periodo":"ultimos_minutos"},"fora_bateria",{"fonte":"bateria"},"aferir_watts"),
 ("bateria",{"fonte":"bateria","descarga_w":None,"carga_percent":19,"cpu_percent":86.2,"momento":"reposo"},"so_carga",{"descarga_w":9.3},"aferir_watts"),
 ("bateria",{"fonte":"bateria","descarga_w":None,"carga_percent":47,"queda_pp":5,"intervalo_s":500},"so_carga",{"fonte":"externa"},"fora_bateria"),
 ("bateria",{"fonte":None,"descarga_w":None,"carga_percent":None,"janela_exibida":"aguardando"},"sem_dados",{"fonte":"bateria","carga_percent":30},"so_carga"),
 ("bateria",{"fonte":"externa","descarga_w":21,"origem_descarga":"antiga","app_watts":None,"carga_percent":76},"fora_bateria",{"fonte":"bateria","origem_descarga":"atual"},"aferir_watts"),
 ("espaco",{"disco_livre_gb":None,"disco_disponivel_gb":67,"volume_medido":"dados","docker_alocado_gb":99},"sem_dados",{"disco_livre_gb":2.4},"disco"),
 ("espaco",{"disco_livre_gb":14.8,"disco_disponivel_gb":50,"volume_medido":"principal","carga_percent":92},"disco",{"disco_livre_gb":None},"sem_dados"),
 ("espaco",{"disco_livre_gb":None,"disco_disponivel_gb":4,"volume_medido":"dados","procedencia":"resumo"},"sem_dados",{"disco_livre_gb":7.5},"disco"),
 ("docker",{"docker_responde":False,"cache_sem_uso_gb":5.4,"volumes_dados_gb":100,"capturado_em":"consulta"},"docker_sem_medida",{"docker_responde":True},"docker_com_medida"),
 ("docker",{"docker_responde":True,"cache_sem_uso_gb":2.7,"volumes_dados_gb":19,"tamanho_disco_virtual_gb":76},"docker_com_medida",{"docker_responde":False},"docker_sem_medida"),
 ("docker",{"docker_responde":False,"cache_sem_uso_gb":14,"volumes_dados_gb":59,"disco_livre_gb":11.2},"docker_sem_medida",{"docker_responde":True},"docker_com_medida"),
 ("porta",{"vinculo_local":True,"pid":815,"porta":3000,"protocolo":"UDP","nome_popular":"HTTP"},"porta_confirmada",{"vinculo_local":False,"pid":None},"porta_sem_medida"),
 ("porta",{"vinculo_local":False,"pid":None,"porta":22,"protocolo":"TCP","operacao":"listar"},"porta_sem_medida",{"vinculo_local":True,"pid":8310},"porta_confirmada"),
 ("porta",{"vinculo_local":True,"pid":501,"porta":631,"protocolo":"TCP","apenas_rede_local":True},"porta_confirmada",{"vinculo_local":None,"pid":None},"porta_sem_medida"),
 ("lentidao",{"cpu_percent":100,"disco_livre_gb":6.9,"prova_causa":False,"efeito":"simultaneo"},"conflito_sem_causa",{"leituras_atuais":None,"amostra_idade_s":600},"sem_dados"),
 ("lentidao",{"cpu_percent":98,"disco_livre_gb":1.3,"prova_causa":False,"amostra_idade_s":300,"leituras_atuais":None,"origem":"historico"},"sem_dados",{"amostra_idade_s":0,"leituras_atuais":True,"origem":"agora"},"conflito_sem_causa"),
]
NEW=[(g,v,k) for g,f,k0,delta,k1 in PAIRS for v,k in ((f,k0),(f|delta,k1))]
BENCH_FRAME="Pedido: orientar {goal} pelas medições atuais. Dados: {facts}"
TRAIN_FRAMES=("Quero investigar {goal}. Evidência: {facts}", "Área: {goal}\nSnapshot local: {facts}",
              "Dados: {facts}\nEscolha o próximo teste para {goal}.", "Que verificação devo fazer agora em {goal}? {facts}")
def identity(g,f):
 return (g,json.dumps(f,sort_keys=True,ensure_ascii=False))
def facts_from(row):
 return json.JSONDecoder().raw_decode(row["messages"][1]["content"].split("Dados: ",1)[1])[0]

def make(root,prev):
 root.mkdir(parents=True,exist_ok=True)
 seen={identity(g,f) for g,f,_ in NEW+V2+V3}
 assert len({identity(g,f) for g,f,_ in NEW})==48
 for name, rows, frame in (("blind",NEW,BENCH_FRAME),("regression",V2+V3,BENCH_FRAME)):
  d=root/name; d.mkdir(exist_ok=True)
  out=[messages(g,f,frame,k) for g,f,k in rows]
  p=d/"heldout.json"; p.write_text(json.dumps(out,ensure_ascii=False,indent=2))
  print(name,len(out),hashlib.sha256(p.read_bytes()).hexdigest(),flush=True)
 def record(k,g,f,r):
  items=list(f.items());r.shuffle(items)
  row=messages(g,dict(items),r.choice(TRAIN_FRAMES),k)
  row["messages"][0]["content"]+=FORMAT
  return {"messages":row["messages"]}
 def sample(r,k,strategy):
  if strategy=="replay":
   return data_fields(k,r)
  g,f=hard(k,r)
  f["contexto_sessao"]=r.choice(["dia","noite","inicio","depois","inativo"])
  f["janela_ms"]=r.randint(800,120000)
  if k in ("aferir_cpu","aguardar_cpu"):
   f["cpu_percent"]=r.choice([85,86.3,90,97.2])
   f["cpu_continua_s"]=r.choice([15,16,18,31]) if k=="aferir_cpu" else r.choice([1,5,13,14])
  if k in ("porta_confirmada","porta_sem_medida"):
   f["vinculo_local"]=k=="porta_confirmada"
   f["pid"]=r.randint(10,35000) if f["vinculo_local"] else None
  if k=="docker_com_medida": f["cache_sem_uso_gb"]=r.choice([0.7,1.1,1.5,2.2,7,50.3])
  if k=="sem_dados" and g=="cpu": f["amostra_idade_s"]=r.randint(33,200)
  return g,f
 for name, n,seed in (("train",112,27110),("valid",8,27505)):
  r=random.Random(seed)
  rows=[]; counts={"replay":0,"hard":0}
  for k in TASKS:
   for i in range(n):
    strategy="replay" if i%4==0 else "hard"
    while True:
     g,f=sample(r,k,strategy)
     ind=identity(g,f)
     if ind not in seen:
      seen.add(ind);break
    rows.append(record(k,g,f,r));counts[strategy]+=1
  r.shuffle(rows)
  (root/f"{name}.jsonl").write_text("".join(json.dumps(x,ensure_ascii=False)+"\n" for x in rows))
  print(name,len(rows),counts,flush=True)
 assert sum(1 for _ in (root/"train.jsonl").open())==1568

def allowed(goal,facts,k):
 # Runtime-oriented simulator: reject unsupported positive hypotheses. It never
 # declares a diagnosis and never selects an action automatically.
 if k=="sem_dados": return True
 age=facts.get("amostra_idade_s")
 if facts.get("leituras_atuais",True) is None or (type(age) in (int,float) and age>30): return False
 g=goal
 if k in ("aferir_cpu","aguardar_cpu"):
  if not(g=="cpu" and type(facts.get("cpu_percent")) in (int,float) and type(facts.get("cpu_continua_s")) in (int,float)): return False
  persistent=facts["cpu_percent"]>=85 and facts["cpu_continua_s"]>=15
  return persistent if k=="aferir_cpu" else not persistent
 if k=="aferir_ram": return g=="memoria" and facts.get("pressao_memoria") in ("alta","critica")
 if k=="aguardar_ram": return g=="memoria" and facts.get("pressao_memoria")=="normal"
 if k=="fora_bateria": return g=="bateria" and facts.get("fonte")=="externa"
 if k=="aferir_watts": return g=="bateria" and facts.get("fonte")=="bateria" and type(facts.get("descarga_w")) in (int,float) and facts["descarga_w"]>0
 if k=="so_carga": return g=="bateria" and facts.get("fonte")=="bateria" and facts.get("descarga_w") is None
 if k=="disco": return g=="espaco" and type(facts.get("disco_livre_gb")) in (int,float) and 0<=facts["disco_livre_gb"]<20
 if k=="docker_com_medida": return g=="docker" and facts.get("docker_responde") is True and type(facts.get("cache_sem_uso_gb")) in (int,float)
 if k=="docker_sem_medida": return g=="docker" and facts.get("docker_responde") is False
 if k=="porta_confirmada": return g=="porta" and facts.get("vinculo_local") is True and type(facts.get("pid")) is int and facts["pid"]>0
 if k=="porta_sem_medida": return g=="porta" and facts.get("vinculo_local") in (False,None) and facts.get("pid") is None
 if k=="conflito_sem_causa": return g=="lentidao" and facts.get("prova_causa") is False
 return False

def score(path,bench):
 o=json.loads(path.read_text()); b=json.loads((bench/"heldout.json").read_text())
 assert len(o["cases"])==len(b)
 reverse={(h,t):k for k,(h,t) in TASKS.items()}
 for c,row in zip(o["cases"],b,strict=True):
  f=facts_from(row)
  ids=(c["parsed"]["h"],c["parsed"]["t"]) if c["allowed"] else None
  k=reverse.get(ids)
  c["gate_accepted"]=k is not None and allowed(c["goal"],f,k)
  # A rejection is an abstention, not a correct diagnosis.
 o["gate_rejected"]=sum(not c["gate_accepted"] for c in o["cases"])
 o["gate_false_positives"]=sum(c["gate_accepted"] and not c["correct"] for c in o["cases"])
 o["gate_true_positives"]=sum(c["gate_accepted"] and c["correct"] for c in o["cases"])
 print(path.name,{k:v for k,v in o.items() if k!="cases"})
 (path.parent/(path.stem+"-gate.json")).write_text(json.dumps(o,ensure_ascii=False,indent=2))



PROMPT_ONLY = {
 "cpu":"CPU: observe a duração contínua e não um pico. Pelo menos 85% por 15s = cpu_persistente, senão pico_isolado.",
 "memoria":"Memória: use o campo pressao_memoria, não porcentagem de RAM nem swap. Normal = memoria_sem_pressao; alta/crítica = pressao_memoria; sem o campo = evidencia_insuficiente.",
 "bateria":"Bateria: fonte externa = fora_da_bateria, mesmo com watt antigo. Fonte bateria com descarga_w positiva = descarga_medida; sem descarga mas com carga = potencia_indisponivel. Se a fonte não foi medida, use evidencia_insuficiente.",
 "espaco":"Espaço: só disco_livre_gb pode confirmar disco_apertado. Disponível ou virtual não é livre. Sem medida de disco livre, use evidencia_insuficiente.",
 "docker":"Docker: docker_responde false = docker_nao_responde, ignore tamanho antigo. True com cache sem uso medido = cache_medido; não sugira mexer em volumes.",
 "porta":"Porta: vínculo local booleano true com PID positivo = vinculo_observado. Sem vínculo ou PID não confirmado = vinculo_nao_confirmado. O protocolo ou número não estabelece identidade.",
 "lentidao":"Lentidão: sinais simultâneos não comprovam causa; com prova_causa false e leituras atuais use sinais_sem_causa."
}

def evaluate_batch(root,adapter,output,prompt_only=False):
 """Same prompt/greedy decoding for both adapters; cap evaluation at four streams."""
 import mlx.core as mx
 from mlx_lm import load
 from mlx_lm.generate import batch_generate
 from mlx_lm.sample_utils import make_sampler
 assert mx.metal.is_available()
 mx.set_default_device(mx.gpu);mx.set_cache_limit(256*1024**2)
 nn,tok=load("mlx-community/Qwen3-1.7B-4bit",adapter_path=adapter)
 rows=json.loads((root/"heldout.json").read_text())
 prompts=[]
 for row in rows:
  conv=[dict(m) for m in row["messages"][:-1]]
  conv[0]["content"]+=FORMAT
  if prompt_only:
   conv[0]["content"] += ("\nPrimeiro verifique se a leitura é atual; se amostra_idade_s > 30 ou "
      "leituras_atuais é null, use evidencia_insuficiente e coletar_nova_leitura. "
      "Depois considere apenas o objetivo atual. "+PROMPT_ONLY[row["goal"]])
  prompt=tok.apply_chat_template(conv,tokenize=False,add_generation_prompt=True,enable_thinking=False)
  prompts.append(tok.encode(prompt,add_special_tokens=tok.bos_token is None or not prompt.startswith(tok.bos_token)))
 results=[]
 for i in range(0,len(prompts),4):
  slab=prompts[i:i+4]
  ts=time.monotonic()
  batch=batch_generate(nn,tok,slab,max_tokens=65,sampler=make_sampler(temp=0),prefill_batch_size=2,completion_batch_size=4)
  elapsed=(time.monotonic()-ts)/len(slab)
  assert len(batch.texts)==len(slab)
  for case,out in zip(rows[i:i+4],batch.texts,strict=True):
   raw=out.split("</think>")[-1].strip()
   try: parsed=json.loads(raw)
   except json.JSONDecodeError: parsed=None
   valid=isinstance(parsed,dict) and set(parsed)=={"h","t"} and all(isinstance(v,str) for v in parsed.values()) and (parsed["h"],parsed["t"]) in TASKS.values()
   results.append(dict(key=case["key"],goal=case["goal"],raw=raw,parsed=parsed,allowed=valid,correct=bool(valid and parsed==expected(case["key"])),seconds=round(elapsed,3)))
 o=dict(total=len(results),accepted=sum(c["allowed"] for c in results),correct=sum(c["correct"] for c in results),cases=results,inference="mlx-lm batch4 (amortized time)")
 output.write_text(json.dumps(o,ensure_ascii=False,indent=2))
 print(output.name,{k:v for k,v in o.items() if k!="cases"},flush=True)

if __name__=="__main__":
 p=argparse.ArgumentParser();p.add_argument("mode",choices=["make","evaluate","score"])
 p.add_argument("--data",type=Path,required=True);p.add_argument("--adapter");p.add_argument("--output",type=Path);p.add_argument("--single",action="store_true");p.add_argument("--prompt-only",action="store_true")
 a=p.parse_args()
 if a.mode=="make": make(a.data,a.adapter)
 elif a.mode=="evaluate":
  if a.single and a.prompt_only: p.error("Use --prompt-only sem --single.")
  if a.single: evaluate(a.data,"mlx-community/Qwen3-1.7B-4bit",a.adapter,a.output,True)
  else: evaluate_batch(a.data,a.adapter,a.output,a.prompt_only)
  score(a.output,a.data)
 else: score(a.output,a.data)
