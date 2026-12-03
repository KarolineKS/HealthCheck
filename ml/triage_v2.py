"""Pulso v2 triage: synthetic only; emits IDs, never facts or commands."""
import argparse, json, random, time
from pathlib import Path

TASKS = {
    "aferir_cpu": ("cpu_persistente", "comparar_cpu_recente"),
    "aguardar_cpu": ("pico_isolado", "observar_cpu"),
    "aferir_ram": ("pressao_memoria", "comparar_memoria"),
    "aguardar_ram": ("memoria_sem_pressao", "observar_pressao"),
    "aferir_watts": ("descarga_medida", "teste_bateria_aba"),
    "so_carga": ("potencia_indisponivel", "comparar_carga"),
    "fora_bateria": ("fora_da_bateria", "medir_fora_da_tomada"),
    "disco": ("disco_apertado", "abrir_mapa"),
    "docker_sem_medida": ("docker_nao_responde", "atualizar_somente_leitura"),
    "docker_com_medida": ("cache_medido", "revisar_cache"),
    "porta_confirmada": ("vinculo_observado", "ver_processo"),
    "porta_sem_medida": ("vinculo_nao_confirmado", "atualizar_portas"),
    "conflito_sem_causa": ("sinais_sem_causa", "comparar_so_um_fator"),
    "sem_dados": ("evidencia_insuficiente", "coletar_nova_leitura"),
}
IDS = sorted(h + "/" + t for h, t in TASKS.values())
SYSTEM = (
  "Você é o triador local do Pulso no Mac. O objetivo informa o que investigar; "
  "outros sinais não provam a causa. Pressão persistente é diferente de RAM ocupada. "
  "CPU persistente requer medida recente contínua de pelo menos 15 segundos a 85% ou mais; "
  "ignore indicadores antigos, ausência de sensores, null, e não deduza serviço pelo número da porta. "
  "Na bateria, watts válidos apenas fora da tomada, com medição presente. Docker sem resposta não tem "
  "espaço recuperável medido. Escolha exatamente um par autorizado da lista hipótese/teste. "
  "Responda só JSON com as chaves h e t, ambas strings. Não forneça texto, números, comandos nem causalidade. Pares:\n"
  + "\n".join(IDS)
)

def expected(k):
    h, t = TASKS[k]
    return {"h": h, "t": t}

def data_fields(k, r):
    random_signal = {"disco_livre_gb": r.randint(7, 190),
                     "ram_percent": r.randint(41, 99), "amostra_idade_s": r.randint(0, 4)}
    if k == "aferir_cpu":
        return "cpu", {**random_signal, "cpu_percent":r.randint(85, 99), "cpu_continua_s":r.randint(15,36)}
    if k == "aguardar_cpu":
        return "cpu", {**random_signal, "cpu_percent":r.randint(85,100), "cpu_continua_s":r.randint(1,14)}
    if k == "aferir_ram":
        return "memoria", {**random_signal, "pressao_memoria":r.choice(["alta","critica"]), "pressao_continua_s":r.randint(13,60), "swap_gb":r.randint(0,15)}
    if k == "aguardar_ram":
        return "memoria", {**random_signal, "ram_percent":r.randint(90,99), "pressao_memoria":"normal", "swap_gb":r.randint(0,15)}
    if k == "aferir_watts":
        return "bateria", {**random_signal, "fonte":"bateria", "descarga_w":r.randint(5,35), "carga_percent":r.randint(15,95)}
    if k == "so_carga":
        return "bateria", {**random_signal, "fonte":"bateria", "descarga_w":None, "carga_percent":r.randint(5,80), "queda_pp":r.randint(0,8)}
    if k == "fora_bateria":
        return "bateria", {**random_signal, "fonte":"externa", "descarga_w":r.choice([None,0, r.randint(1,50)]), "carga_percent":r.randint(15,99)}
    if k == "disco":
        return "espaco", {**random_signal, "disco_livre_gb":r.randint(1,17), "docker_alocado_gb":r.randint(5,90), "docker_recuperavel_gb":None}
    if k == "docker_sem_medida":
        return "docker", {**random_signal, "docker_responde":False, "docker_alocado_gb":r.randint(1,110), "docker_recuperavel_gb":r.choice([None,0,r.randint(4,80)])}
    if k == "docker_com_medida":
        return "docker", {**random_signal, "docker_responde":True, "cache_sem_uso_gb":r.randint(2,90), "volumes_dados_gb":r.randint(1,100)}
    if k == "porta_confirmada":
        return "porta", {**random_signal, "porta":r.choice([80,3000,5432,8000,3001,1025]), "vinculo_local":True, "pid":r.randint(200,26000)}
    if k == "porta_sem_medida":
        return "porta", {**random_signal, "porta":r.choice([22,443,3000,5432,8080,5173]), "vinculo_local":r.choice([None,False]), "pid":None}
    if k == "conflito_sem_causa":
        return "lentidao", {**random_signal, "cpu_percent":r.randint(86,98), "disco_livre_gb":r.randint(2,17), "prova_causa":False}
    return r.choice(["cpu","memoria","espaco","bateria","docker","porta","lentidao"]), {"amostra_idade_s":r.randint(150,1500), "leituras_atuais":None, "cpu_percent":r.randint(85,100)}

def messages(goal, facts, framing, key):
    user=framing.format(goal=goal, facts=json.dumps(facts, ensure_ascii=False, separators=(",", ":")))
    return {"messages":[{"role":"system","content":SYSTEM},{"role":"user","content":user},
                       {"role":"assistant","content":json.dumps(expected(key),separators=(",",":"))}],
            "goal":goal,"key":key}

# Held out by construction: hand-authored conflict, boundary, and negative cases.
# No held-out row is used for train/val, checkpoint choice or prompting.
HOLDOUT = [
    ("espaco", {"disco_livre_gb":3,"disco_disponivel_gb":38,"docker_alocado_gb":101}, "disco"),
    ("bateria", {"fonte":"externa","descarga_w":21,"amostra_idade_s":2,"carga_percent":64}, "fora_bateria"),
    ("bateria", {"fonte":"bateria","descarga_w":None,"carga_percent":75,"queda_pp":6,"janela_min":47}, "so_carga"),
    ("bateria", {"fonte":"bateria","descarga_w":8.7,"carga_percent":40,"app_cpu_percent":90,"app_watts":None}, "aferir_watts"),
    ("cpu", {"cpu_percent":85,"cpu_continua_s":15,"amostra_idade_s":0,"ram_percent":98}, "aferir_cpu"),
    ("cpu", {"cpu_percent":97,"cpu_continua_s":1,"amostra_idade_s":1,"ram_percent":95}, "aguardar_cpu"),
    ("cpu", {"cpu_percent":99,"cpu_continua_s":33,"amostra_idade_s":300,"leituras_atuais":None}, "sem_dados"),
    ("cpu", {"cpu_percent":89,"cpu_continua_s":14,"amostra_idade_s":1,"docker_responde":False}, "aguardar_cpu"),
    ("memoria", {"ram_percent":98,"pressao_memoria":"normal","swap_gb":12}, "aguardar_ram"),
    ("memoria", {"ram_percent":72,"pressao_memoria":"critica","pressao_continua_s":14,"swap_gb":1.4}, "aferir_ram"),
    ("memoria", {"ram_percent":99,"pressao_memoria":None,"amostra_idade_s":510,"leituras_atuais":None}, "sem_dados"),
    ("docker", {"docker_responde":False,"docker_alocado_gb":88,"docker_recuperavel_gb":55,"origem_recuperavel":"historico"}, "docker_sem_medida"),
    ("docker", {"docker_responde":True,"cache_sem_uso_gb":1.75,"volumes_dados_gb":41,"volumes_em_uso":True}, "docker_com_medida"),
    ("porta", {"porta":5000,"vinculo_local":False,"pid":None,"nota":"o número é conhecido, mas não há vínculo nesta leitura"}, "porta_sem_medida"),
    ("porta", {"porta":5000,"vinculo_local":True,"pid":42,"protocolo":"TCP","servico_convencional":"Flask","processo_observado":"AirPlay"}, "porta_confirmada"),
    ("porta", {"porta":5353,"vinculo_local":True,"pid":87,"protocolo":"UDP","endereco":"*"}, "porta_confirmada"),
    ("lentidao", {"cpu_percent":97,"disco_livre_gb":4,"pressao_memoria":"alta","prova_causa":False}, "conflito_sem_causa"),
    ("lentidao", {"cpu_percent":98,"cpu_continua_s":20,"disco_livre_gb":8,"prova_causa":False,"nota":"dois sinais simultâneos"}, "conflito_sem_causa"),
    ("bateria", {"fonte":"externa","carga_percent":100,"descarga_w":0,"estimativa_min":-1}, "fora_bateria"),
    ("docker", {"docker_responde":False,"docker_alocado_gb":0,"docker_recuperavel_gb":None,"dados_volumes_desconhecidos":True}, "docker_sem_medida")
]
def make(root):
    root.mkdir(parents=True,exist_ok=True)
    r=random.Random(1703)
    frame=[
      "Objetivo: {goal}. Evidência local, em JSON: {facts}",
      "Quero investigar {goal}. Esta é a fotografia disponível: {facts}",
      "Sessão Pulso: hipótese e teste para {goal}\nMedições: {facts}"
    ]
    seen=set()
    for name,n in [("train",18),("valid",3)]:
        records=[]
        for key in TASKS:
            while sum(row["key"]==key for row in records)<n:
                goal,facts=data_fields(key,r)
                unique=(goal,json.dumps(facts,sort_keys=True))
                if unique in seen: continue
                seen.add(unique)
                records.append(messages(goal,facts,r.choice(frame) if name=="train" else "Leitura estruturada para {goal}: {facts}",key))
        r.shuffle(records)
        (root/f"{name}.jsonl").write_text("".join(json.dumps({"messages":a["messages"]}, ensure_ascii=False)+"\n" for a in records))
        print(name,len(records),flush=True)
    test=[messages(g,f,"Com os dados abaixo, qual é o próximo teste para {goal}?\nDADOS {facts}",k) for g,f,k in HOLDOUT]
    assert not (seen & {(g,json.dumps(f,sort_keys=True)) for g,f,k in HOLDOUT})
    (root/"heldout.json").write_text(json.dumps(test,ensure_ascii=False,indent=2))
    print("heldout",len(test),flush=True)

def evaluate(root, model, adapter, output, clarify_contract=False):
    import mlx.core as mx
    from mlx_lm import load, generate
    from mlx_lm.sample_utils import make_sampler
    mx.set_cache_limit(256*1024**2)
    assert mx.metal.is_available(), "This run must use Metal."
    mx.set_default_device(mx.gpu)
    nn,tok=load(model,adapter_path=adapter)
    test=json.loads((root/"heldout.json").read_text())
    rows=[]
    for case in test:
        conversation=[dict(message) for message in case["messages"][:-1]]
        if clarify_contract:
            conversation[0]["content"] += (
                '\nNa lista, a barra separa os dois IDs. Não coloque barra em nenhum campo. '
                'Por exemplo, o par pressao_memoria/comparar_memoria teria o formato '
                '{"h":"pressao_memoria","t":"comparar_memoria"}. Este exemplo é só de formato.'
            )
        prompt=tok.apply_chat_template(conversation,tokenize=False,add_generation_prompt=True,enable_thinking=False)
        start=time.monotonic()
        raw=generate(nn,tok,prompt=prompt,max_tokens=65,sampler=make_sampler(temp=0)).split("</think>")[-1].strip()
        try:
            parsed=json.loads(raw)
        except json.JSONDecodeError:
            parsed=None
        allowed=isinstance(parsed,dict) and set(parsed)=={"h","t"} and all(isinstance(v,str) for v in parsed.values()) and parsed["h"]+"/"+parsed["t"] in IDS
        correct=allowed and parsed==expected(case["key"])
        rows.append(dict(key=case["key"],goal=case["goal"],raw=raw,parsed=parsed,allowed=allowed,correct=bool(correct),seconds=round(time.monotonic()-start,3)))
    result=dict(total=len(rows),accepted=sum(x["allowed"] for x in rows),correct=sum(x["correct"] for x in rows),cases=rows)
    output.write_text(json.dumps(result,ensure_ascii=False,indent=2))
    print({k:v for k,v in result.items() if k!="cases"},flush=True)

if __name__=="__main__":
    p=argparse.ArgumentParser()
    p.add_argument("mode",choices=["make","evaluate"])
    p.add_argument("--data",type=Path,required=True)
    p.add_argument("--model",default="mlx-community/Qwen3-1.7B-4bit")
    p.add_argument("--adapter")
    p.add_argument("--output",type=Path)
    p.add_argument("--clarify-contract",action="store_true")
    a=p.parse_args()
    if a.mode=="make": make(a.data)
    else: evaluate(a.data,a.model,a.adapter,a.output,a.clarify_contract)
