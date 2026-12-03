"""Contrastive synthetic training and a separately authored blind evaluation."""
import argparse
import copy
import json
import random
import shutil
from pathlib import Path
from triage_v2 import TASKS, HOLDOUT as V2_TEST, data_fields, messages, evaluate

# These scenarios do not drive training or checkpoint selection.
V3_TEST = [
 ("cpu", {"cpu_percent":91,"cpu_continua_s":15,"amostra_idade_s":3,"ram_percent":97}, "aferir_cpu"),
 ("cpu", {"cpu_percent":91,"cpu_continua_s":14,"amostra_idade_s":3,"ram_percent":97}, "aguardar_cpu"),
 ("cpu", {"cpu_percent":99,"cpu_continua_s":42,"amostra_idade_s":85,"leituras_atuais":None,"temperatura_antiga":"serious"}, "sem_dados"),
 ("cpu", {"cpu_percent":87,"cpu_continua_s":30,"amostra_idade_s":1,"pressao_memoria":"normal","docker_responde":False}, "aferir_cpu"),
 ("memoria", {"ram_percent":97,"pressao_memoria":"normal","swap_gb":18.3,"amostra_idade_s":1}, "aguardar_ram"),
 ("memoria", {"ram_percent":74,"pressao_memoria":"alta","pressao_continua_s":24,"swap_gb":0,"amostra_idade_s":1}, "aferir_ram"),
 ("memoria", {"ram_percent":99,"pressao_memoria":None,"swap_gb":17,"amostra_idade_s":0}, "sem_dados"),
 ("bateria", {"fonte":"bateria","descarga_w":None,"carga_percent":57,"queda_pp":3,"intervalo_s":780}, "so_carga"),
 ("bateria", {"fonte":"externa","descarga_w":18.2,"origem_descarga":"sessao_anterior","carga_percent":54}, "fora_bateria"),
 ("bateria", {"fonte":"bateria","descarga_w":7.9,"carga_percent":13,"app_watts":None}, "aferir_watts"),
 ("bateria", {"fonte":None,"descarga_w":None,"carga_percent":None,"leituras_atuais":None}, "sem_dados"),
 ("espaco", {"disco_livre_gb":4.9,"disco_disponivel_gb":71,"docker_alocado_gb":60}, "disco"),
 ("espaco", {"disco_livre_gb":16.5,"disco_recuperavel_gb":None,"snapshot":True,"ram_percent":97}, "disco"),
 ("espaco", {"disco_livre_gb":None,"disco_disponivel_gb":None,"docker_alocado_gb":84}, "sem_dados"),
 ("docker", {"docker_responde":False,"docker_recuperavel_gb":46,"origem_recuperavel":"cache_antigo","docker_alocado_gb":84}, "docker_sem_medida"),
 ("docker", {"docker_responde":True,"cache_sem_uso_gb":1.2,"volumes_dados_gb":84,"disco_livre_gb":6}, "docker_com_medida"),
 ("docker", {"docker_responde":False,"docker_recuperavel_gb":0,"docker_alocado_gb":72,"disco_livre_gb":51}, "docker_sem_medida"),
 ("porta", {"porta":9229,"vinculo_local":True,"pid":783,"protocolo":"TCP","endereco":"127.0.0.1"}, "porta_confirmada"),
 ("porta", {"porta":5353,"vinculo_local":False,"pid":None,"nome_convencional":"mDNS"}, "porta_sem_medida"),
 ("porta", {"porta":443,"vinculo_local":True,"pid":99,"protocolo":"UDP","processo_observado":"Python"}, "porta_confirmada"),
 ("lentidao", {"cpu_percent":97,"disco_livre_gb":6,"pressao_memoria":"critica","prova_causa":False}, "conflito_sem_causa"),
 ("lentidao", {"cpu_percent":88,"disco_livre_gb":3,"docker_responde":False,"prova_causa":False}, "conflito_sem_causa"),
 ("memoria", {"ram_percent":92,"pressao_memoria":"normal","swap_gb":2.7,"disco_livre_gb":5}, "aguardar_ram"),
 ("bateria", {"fonte":"bateria","descarga_w":26.4,"carga_percent":21,"cpu_percent":94,"prova_causa":False}, "aferir_watts"),
]
FORMAT=(
 '\nNa lista, a barra separa os dois IDs. Não coloque barra em nenhum campo. '
 'Por exemplo, o par pressao_memoria/comparar_memoria teria o formato '
 '{"h":"pressao_memoria","t":"comparar_memoria"}. Este exemplo é só de formato.'
)

def key_of(goal, facts):
 return (goal,json.dumps(facts,sort_keys=True))

def hard(k, r):
 goal,f=data_fields(k,r)
 # Correlated distractors intentionally vary in the same directions for both classes.
 f.update({"evento":r.choice(["apos_video","terminou_build","sem_tarefa","reposo","voltou_da_tomada"]),
           "disco_livre_gb":r.choice([r.randint(1,20),r.randint(50,150)]),
           "ram_percent":r.randint(67,99),"swap_gb":r.choice([0,3.2,7,12.5,21])})
 if k in ("aferir_cpu","aguardar_cpu"):
  f["cpu_percent"]=r.randint(85,93)
  f["cpu_continua_s"]=r.choice([15,16,17,19]) if k=="aferir_cpu" else r.choice([7,12,13,14])
  f["docker_responde"]=False
 if k=="disco":
  f["disco_livre_gb"]=r.choice([3,5.1,7.8,11.2,15.8,17])
  f["disco_disponivel_gb"]=r.randint(32,74)
 if k in ("aferir_watts","fora_bateria"):
  f["descarga_w"]=r.choice([8.5,13.6,16,19.3,25.4,31.5])
  f["cpu_percent"]=r.randint(85,98)
 if k=="docker_sem_medida":
  f["docker_recuperavel_gb"]=r.choice([None,0,25.7,61.2])
  f["origem_recuperavel"]="cache_antigo"
 if k in ("porta_confirmada","porta_sem_medida"):
  f["protocolo"]=r.choice(["TCP","UDP"])
  f["porta"]=r.choice([443,3000,5000,5353,9229])
  f["nome_convencional"]=r.choice(["HTTP","Flask","PostgreSQL","mDNS"])
 if k=="sem_dados":
  f=copy.copy(f)
  kind=r.choice(["stale","missing"])
  if kind=="stale":
   goal="cpu"; f.update(amostra_idade_s=r.randint(38,420),cpu_percent=r.randint(87,100),cpu_continua_s=r.randint(20,66),leituras_atuais=None)
  else:
   goal=r.choice(["memoria","espaco","bateria"])
   f.pop("cpu_percent",None)
   f["amostra_idade_s"]=r.randint(0,4)
   f["leituras_atuais"]=None
   if goal=="memoria": f.update(pressao_memoria=None)
   if goal=="espaco": f.update(disco_livre_gb=None,disco_disponivel_gb=None,docker_alocado_gb=r.randint(45,100))
   if goal=="bateria": f.update(fonte=None,descarga_w=None,carga_percent=None)
 return goal,f

def generate(root):
 root.mkdir(parents=True,exist_ok=True)
 r=random.Random(61268)
 templates=[
  "Objetivo {goal}; observação do Mac: {facts}",
  "Selecione um teste para {goal}. Evidência: {facts}",
  "Contexto: {facts}. Área selecionada: {goal}.",
  "Prioridade da pessoa: {goal}\nSnapshot local: {facts}",
 ]
 holdout=V3_TEST+V2_TEST
 excluded={key_of(g,d) for g,d,_ in holdout}
 seen=set(excluded)
 for name, per in [("train",30),("valid",4)]:
  rows=[]
  for k in TASKS:
   for i in range(per):
    while True:
     goal,facts=hard(k,r) if i%5 else data_fields(k,r)
     identity=key_of(goal,facts)
     if identity not in seen:
      seen.add(identity); break
    items=list(facts.items()); r.shuffle(items)
    row=messages(goal,dict(items),r.choice(templates),k)
    row["messages"][0]["content"]+=FORMAT
    rows.append({"messages":row["messages"]})
  r.shuffle(rows)
  (root/f"{name}.jsonl").write_text("".join(json.dumps(x,ensure_ascii=False)+"\n" for x in rows))
  print(name,len(rows),flush=True)
 for dir_name, table in [("new",V3_TEST),("regression",V2_TEST)]:
  dest=root/dir_name
  dest.mkdir(exist_ok=True)
  frame=("Problema selecionado: {goal}. Escolha o próximo teste usando o estado atual: {facts}" if dir_name=="new"
         else "Com os dados abaixo, qual é o próximo teste para {goal}?\nDADOS {facts}")
  entries=[messages(g,f,frame,k) for g,f,k in table]
  (dest/"heldout.json").write_text(json.dumps(entries,ensure_ascii=False,indent=2))
  print(dir_name,len(entries),flush=True)

if __name__=="__main__":
 p=argparse.ArgumentParser()
 p.add_argument("mode",choices=["make","evaluate"])
 p.add_argument("--data",type=Path,required=True)
 p.add_argument("--adapter")
 p.add_argument("--output",type=Path)
 a=p.parse_args()
 if a.mode=="make": generate(a.data)
 else: evaluate(a.data,"mlx-community/Qwen3-1.7B-4bit",a.adapter,a.output,clarify_contract=True)
