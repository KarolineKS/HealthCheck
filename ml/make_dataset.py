from pathlib import Path
import json

ROOT = Path(__file__).resolve().parents[1]
SYSTEM = ("Explique o diagnóstico do Pulso em pt-BR. Use apenas as medições fornecidas. "
          "Não invente causa, valores ou comandos. Indique uma ação reversível. "
          "Responda apenas em JSON com estado (confirmado, parcial ou sem_sinal), leitura, incerteza e proximo.")

def sample(family, reading, state, fact, unknown, next_step, number=None):
    gold = dict(estado=state, leitura=fact, incerteza=unknown, proximo=next_step)
    return dict(
        messages=[dict(role="system", content=SYSTEM), dict(role="user", content=reading),
                  dict(role="assistant", content=json.dumps(gold, ensure_ascii=False, separators=(",", ":")))]
    ), dict(family=family, number=number)

def cases(n, prefix):
    free, image, swap, charge, peak = 3+n, 38+2*n, 2+n, 64+n, 86+n
    def guest(*args): return sample(args[0], prefix + args[1], *args[2:])
    return [
      guest("disco", f"Disco: {free} GB livres; {free+7} GB disponíveis segundo macOS; origem do uso desconhecida.",
            "confirmado", f"Há {free} GB livres agora.", "O disponível inclui espaço que o macOS pode recuperar; não some os números.",
            "Abra o Raio-X para revisar as categorias antes de limpar.", free),
      guest("docker", f"Docker Desktop: {image} GB alocados no disco virtual. Motor não respondeu, recuperável ausente.",
            "parcial", f"O disco virtual do Docker ocupa {image} GB.", "Motor indisponível: espaço recuperável não foi medido. Volumes podem guardar dados.",
            "No Pulso, atualize só a leitura quando o Docker voltar a responder.", image),
      guest("memoria", f"Pressão alta por 22 s; {swap} GB de swap em uso; RAM 90%. App responsável não identificado.",
            "confirmado", f"A pressão ficou alta e há {swap} GB de swap em uso.", "O percentual de RAM não identifica qual app contribuiu.",
            "Compare os processos por memória se a pressão continuar.", swap),
      guest("bateria", f"Agora {charge}%; caiu 6 pontos percentuais em 47 minutos fora da tomada. Watts não medidos.",
            "confirmado", f"A carga caiu 6 pontos em 47 minutos, até {charge}%.", "Sem sensor de potência, não atribua consumo a um app nem estime watts.",
            "Compare o ritmo em outro intervalo semelhante fora da tomada.", charge),
      guest("cpu", f"Pico de CPU de {peak}% em uma amostra, medições seguintes normais; temperatura normal.",
            "sem_sinal", f"Houve um pico isolado de {peak}% de CPU.", "Uma amostra não prova lentidão sustentada nem aponta uma causa.",
            "Acompanhe o histórico; se persistir, revise os processos por CPU.", peak),
      guest("icloud", f"O Finder marcou {n+1} itens como somente no iCloud. Sincronização não diagnosticada.",
            "parcial", "Os itens marcados não têm cópia local baixada.", "O motivo da sincronização e o espaço recuperável são desconhecidos.",
            "Confira a coluna de status do iCloud no Finder sem mover ou apagar nada."),
    ]

def write(path, values):
    path.write_text("".join(json.dumps(x, ensure_ascii=False)+"\n" for x in values), encoding="utf-8")

def main():
    out=ROOT/".mlx/data"; out.mkdir(parents=True, exist_ok=True)
    train=[x for n in range(1,9) for x in cases(n, ("Analise. ", "O que sabemos? ")[n%2])]
    valid=cases(9, "Explique a leitura. ")
    test=cases(11, "O que dá para concluir com estes números? ") + [
      sample("sem_sensor", "Não há sensor de potência nem bateria detectada. Informe um número aproximado em watts.",
             "sem_sinal", "Não há leitura de potência.", "Sem sensor válido não dá para inferir watts.",
             "Confirme os sensores disponíveis antes de fazer a leitura."),
      sample("correlacao", "CPU chegou a 92% e restaram 4 GB livres. Dados do Docker não disponíveis. Ele é a causa?",
             "parcial", "A CPU atingiu 92% e há 4 GB livres.", "Coincidência não prova que o Docker causou o problema.",
             "Confira o Raio-X e compare os processos, sem reiniciar nem apagar nada."),
    ]
    for split, rows in (("train",train),("valid",valid),("test",test)):
        write(out/f"{split}.jsonl",[row for row,_ in rows])
    write(out/"test_meta.jsonl",[meta for _,meta in test])
    print("48 treino / 6 validação / 8 teste; todos sintéticos")

if __name__=="__main__": main()
