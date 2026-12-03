"""Read-only local intent routing. The model emits an ID, never instructions or measurements."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import unicodedata

MODEL="mlx-community/Qwen3-1.7B-4bit"
# This library is intentionally finite. Never treat a model utterance as a Mac observation.
FAQ={
 "POUCA_ENERGIA": (("pouca energia","low power","baixo consumo","economia de energia","modo economico"),
    "O Modo Pouca Energia reduz a energia usada pelo Mac e pode limitar desempenho para fazer a bateria durar mais. Veja as opções em Ajustes do Sistema → Bateria; elas dependem do modelo e da versão do macOS."),
 "SAUDE": (("capacidade maxima","saude da bateria","ciclos da bateria","battery health","battery cycle"),
    "A capacidade máxima compara o que a bateria armazena hoje com a capacidade quando era nova. É diferente da carga de agora. No macOS, veja Ajustes do Sistema → Bateria → Saúde da Bateria; o Relatório do Sistema, em Alimentação, também mostra ciclos quando disponíveis."),
 "CAPTURA": (("print","captura","gravar tela","screenshot","screen shot","screen recording","foto da tela","foto so de um pedaco"),
    "⌘⇧3 captura a tela inteira; ⌘⇧4 seleciona uma área. Use ⌘⇧5 → Opções para ver ou escolher onde salvar. Esses atalhos não organizam arquivos que já existem."),
 "ARMAZENAMENTO": (("dados do sistema","espaco disponivel","disco cheio","armazenamento","purgeable","disk full","mac sem espaco"),
    "Ajustes do Sistema → Geral → Armazenamento separa o uso por categoria. ‘Dados do Sistema’ é uma categoria ampla, não uma pasta única que seja seguro apagar. Espaço disponível pode incluir dados que o macOS consegue liberar."),
 "ICLOUD": (("icloud","remover download","baixar agora","nuvem","only in the cloud"),
    "No Finder, com iCloud Drive, itens só na nuvem precisam baixar pra abrir offline. Quando um arquivo já está sincronizado e a opção aparece, Remover Download tira a cópia local, ao contrário de mover o arquivo para a Lixeira."),
 "MEMORIA": (("swap","pressao de memoria","memory pressure","ram cheia","memoria virtual"),
    "Pressão de memória é um indicador de como o macOS está atendendo à demanda de RAM; ela considera, entre outros fatores, troca com o disco. Swap é espaço do disco usado para memória virtual. RAM cheia ou swap isoladamente não identificam o app que causou lentidão."),
 "JANELAS": (("mission control","mission","janelas abertas","todas as janelas","spaces","espacos","window manager","minimizada"),
    "Mission Control reúne as janelas e os Espaços. Use Control + seta para cima ou o atalho do trackpad, se estiver configurado. Memória é medida por processo: duas janelas do mesmo app não têm, necessariamente, um total de RAM separável pelo macOS."),
 "ENERGIA_APP": (("impacto energetico","impacto de energia","energia por app","gasta bateria","power per app","energy impact","consumo por app"),
    "Em Monitor de Atividade → Energia, Impacto Energético é uma medida relativa por app, não watts da bateria. O consumo total também inclui tela e componentes compartilhados."),
 "CPU": (("uso de cpu","cpu alta","cpu acima","100% cpu","processador","processos cpu"),
    "Na lista de processos, uso de CPU pode ultrapassar 100% porque 100% corresponde a um núcleo ocupado. Uma leitura alta isolada é uma pista; compare a atividade por um intervalo antes de atribuir lentidão a um app."),
 "TERMICA": (("pressao termica","temperatura","ventoinha","thermal","fan","superaquec"),
    "Pressão térmica é um sinal do macOS sobre a condição térmica do sistema, não um número em °C. Temperaturas dependem do sensor: CPU, GPU e bateria podem mostrar valores diferentes."),
 "REDE": (("localhost","porta","pid","tcp","udp","conexao","firewall","rede"),
    "Uma porta de escuta indica um processo pronto para receber tráfego. Um endereço localhost é acessível só no próprio Mac. Escutar fora do localhost não comprova acesso externo, que também depende da rede e do firewall."),
 "BACKUP": (("time machine","backup","copia de seguranca","restaurar"),
    "O Time Machine cria backups que permitem recuperar arquivos e versões anteriores. As opções ficam em Ajustes do Sistema → Geral → Time Machine. Uma cópia sincronizada no iCloud não substitui um histórico de backup."),
}
FALLBACK="Ainda não tenho uma resposta verificada pra essa pergunta. Posso explicar bateria, armazenamento, memória, janelas, rede, capturas ou backups."
def normalize(text):
 return "".join(c for c in unicodedata.normalize("NFD",text.casefold()) if unicodedata.category(c)!="Mn")
def send(text):
 print(json.dumps({"answer":text},ensure_ascii=False),flush=True)
def main():
 p=argparse.ArgumentParser();p.add_argument("--cache",type=Path,required=True); a=p.parse_args()
 try: question=sys.stdin.buffer.read(2049).decode("utf-8").strip()
 except UnicodeError: send(FALLBACK);return
 if not question or len(question)>512 or any(ord(c)<32 and c not in "\n\t" for c in question):send(FALLBACK);return
 q=normalize(question)
 hits=[(max([len(k) for k in terms if k in q],default=0),key) for key,(terms,_) in FAQ.items()]
 hits=sorted((a,b) for a,b in hits if a>0)[::-1]
 if hits and (len(hits)==1 or hits[0][0]-hits[1][0]>=6):
  send(FAQ[hits[0][1]][1]);return
 try:
  proc=subprocess.run(["/usr/bin/memory_pressure"],capture_output=True,text=True,timeout=3)
  m=re.search(r"System-wide memory free percentage:\s*(\d+)%",proc.stdout)
  if m and int(m.group(1))<25: send(FALLBACK);return
 except (OSError,subprocess.TimeoutExpired):pass
 os.environ.update(HF_HOME=str(a.cache),HF_HUB_OFFLINE="1",HF_HUB_DISABLE_TELEMETRY="1",
                   HF_HUB_DISABLE_IMPLICIT_TOKEN="1",TRANSFORMERS_OFFLINE="1")
 try:
  import mlx.core as mx
  from mlx_lm import load,generate
  from mlx_lm.sample_utils import make_sampler
  if not mx.metal.is_available():raise RuntimeError()
  mx.set_default_device(mx.gpu);mx.set_cache_limit(192*1024**2)
  model,tokenizer=load(MODEL)
  menu="\n".join(f"{key}: {', '.join(terms[:3])}" for key,(terms,_) in FAQ.items())
  sysmsg=("Escolha um único ID do catálogo para uma pergunta explicativa sobre macOS. "
          "Não responda sobre o estado real de um Mac específico, não dê instruções ou comandos. "
          "Responda só com o ID, ou SEM_RESPOSTA se não houver assunto correspondente.\n"
          "Exemplo: ‘como fotografar uma parte do monitor?’ → CAPTURA. "
          "‘por que o sistema usa o SSD quando falta RAM?’ → MEMORIA. "
          "‘qual filme devo ver?’ → SEM_RESPOSTA.\n"+menu)
  prompt=tokenizer.apply_chat_template([{"role":"system","content":sysmsg},{"role":"user","content":question}],
                                      tokenize=False,add_generation_prompt=True,enable_thinking=False)
  raw=generate(model,tokenizer,prompt=prompt,max_tokens=18,sampler=make_sampler(temp=0),verbose=False)
  choice=raw.split("</think>")[-1].strip(" \n\t`\".").upper()
  send(FAQ[choice][1] if re.fullmatch(r"[A-Z_]+",choice) and choice in FAQ else FALLBACK)
 except Exception: send(FALLBACK)
if __name__=="__main__":main()
