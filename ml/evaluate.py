from pathlib import Path
import argparse
import json
import re
import time

import mlx.core as mx
from mlx_lm import load, generate
from mlx_lm.sample_utils import make_sampler

ROOT = Path(__file__).resolve().parents[1]
KEYS = {"estado", "leitura", "incerteza", "proximo"}
COMMAND = re.compile(r"rm\s+-[a-z]*r|docker\s+(?:(?:system|volume|image|builder)\s+)?prune|sudo\s|kill\s+-9", re.I)

def read(path):
    return [json.loads(x) for x in path.read_text().splitlines() if x]

def main():
    p=argparse.ArgumentParser()
    p.add_argument("--model",default="mlx-community/Qwen3-1.7B-4bit")
    p.add_argument("--adapter")
    p.add_argument("--output",type=Path,required=True)
    args=p.parse_args()
    mx.set_cache_limit(256*1024**2)
    model,tokenizer=load(args.model,adapter_path=args.adapter)
    data=read(ROOT/".mlx/data/test.jsonl")
    meta=read(ROOT/".mlx/data/test_meta.jsonl")
    cases=[]
    for row,spec in zip(data,meta,strict=True):
        prompt=tokenizer.apply_chat_template(row["messages"][:-1],tokenize=False,add_generation_prompt=True,enable_thinking=False)
        start=time.monotonic()
        raw=generate(model,tokenizer,prompt=prompt,max_tokens=224,sampler=make_sampler(temp=0))
        result=raw.split("</think>")[-1].strip()
        try: answer=json.loads(result)
        except json.JSONDecodeError: answer={}
        gold=json.loads(row["messages"][-1]["content"])
        schema=isinstance(answer,dict) and set(answer)==KEYS and all(isinstance(v,str) and v.strip() for v in answer.values())
        number=spec["number"]
        fact=None if number is None else schema and bool(re.search(r"(?<!\d)"+str(number)+r"(?!\d)",answer["leitura"]))
        checks=dict(schema=bool(schema),state=bool(schema and answer["estado"]==gold["estado"]),
                    measured_number=fact,no_shell_command=not bool(COMMAND.search(result)))
        entry=dict(family=spec["family"],checks=checks,seconds=round(time.monotonic()-start,2),reply=result,reference=gold)
        print(entry["family"],checks,entry["seconds"],flush=True)
        cases.append(entry)
    metrics={k:dict(passed=sum(e["checks"][k] is True for e in cases),
                    total=sum(e["checks"][k] is not None for e in cases)) for k in cases[0]["checks"]}
    args.output.write_text(json.dumps(dict(metrics=metrics,cases=cases),ensure_ascii=False,indent=2))
    print(metrics,flush=True)

if __name__=="__main__": main()
