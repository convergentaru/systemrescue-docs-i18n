#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""MVP «Судебный полигон» для дела Саши (Золотов А.В., ч.4 ст.159 УК РФ).

Соединяет готовые компоненты:
- Case RAG (гибридный поиск по делу: структура из 06_case_rag/search_case_rag.py)
- Judicial RAG (FTS по судебной практике)
- Интерактивную веб-сцену заседания (самодостаточный HTML)

Запуск:  /home/oleg/.venvs/qwen3-tts-fast/bin/python polymer_server.py [--port 8895]
Требования: работает bge-эмбеддер на 127.0.0.1:8890 (для hybrid-case), либо используется
            lexical-фолбэк, если dense недоступен.
"""
from __future__ import annotations

import argparse
import json
import sqlite3
import urllib.request
from pathlib import Path

from fastapi import FastAPI, Request
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
import uvicorn

ROOT = Path(__file__).resolve().parents[1]
CASE_DB = ROOT / "06_case_rag" / "case_rag.sqlite3"
JUD_DB = ROOT / "08_judicial_rag" / "judicial_rag.sqlite3"
CASE_ID = "zhukovka_mkd14"

# импортируем реюзабельный поиск по делу
import sys
sys.path.insert(0, str(ROOT / "06_case_rag"))
import search_case_rag as case

app = FastAPI(title="Судебный полигон — дело Саши")


def judicial_search(query: str, limit: int = 6) -> list[dict]:
    """FTS5-поиск по судебной практике (Judicial RAG)."""
    try:
        con = sqlite3.connect(f"file:{JUD_DB}?mode=ro", uri=True)
    except Exception as e:
        return [{"error": f"judicial db: {e}"}]
    try:
        q = " OR ".join(f'"{t}"' for t in case.terms(query))
        rows = con.execute(
            """SELECT c.decision_id, c.court_name, c.case_number, c.decision_date,
                      c.section_heading, substr(c.text,1,500)
               FROM judicial_chunks_fts f
               JOIN judicial_chunks c ON c.chunk_id=f.chunk_id
               WHERE judicial_chunks_fts MATCH ?
               ORDER BY rank LIMIT ?""",
            (q, limit),
        ).fetchall()
        return [
            {"decision_id": r[0], "court": r[1], "case_number": r[2],
             "date": r[3], "section": r[4], "text": r[5]}
            for r in rows
        ]
    except Exception as e:
        return [{"error": f"judicial match: {e}", "query": query}]
    finally:
        con.close()


def case_search(query: str, limit: int = 6) -> dict:
    """Гибридный (lexical+dense) поиск по делу, с фолбэком на lexical."""
    con = sqlite3.connect(f"file:{CASE_DB}?mode=ro", uri=True)
    result = {"hybrid": None, "lexical": None, "dense_available": False, "items": []}
    try:
        lex = case.lexical_search(con, query, CASE_ID, limit)
        # lexical_search возвращает кортежи: (chunk_id, source_key, source_id,
        #   source_name, page_no, ocr_status, text, excerpt, lexical_score)
        result["lexical"] = [
            {"source": r[3], "page": r[4],
             "text": (r[6] or "")[:400]} for r in (lex or [])
        ]
        try:
            qvec = case.query_embedding(query)
            dense = case.dense_search(con, qvec, CASE_ID, limit)
            result["dense_available"] = True
            result["hybrid"] = [
                {"source": r.get("source_name"), "page": r.get("page_no"),
                 "score": round(r.get("rrf", 0), 4), "text": r.get("text", "")[:400]}
                for r in (dense or [])
            ]
            result["items"] = result["hybrid"]
        except Exception:
            result["items"] = result["lexical"]
    finally:
        con.close()
    return result


@app.get("/")
def index():
    return FileResponse(str(ROOT / "04_analysis" / "courtroom.html"))


@app.post("/api/case")
async def api_case(req: Request):
    body = await req.json()
    q = (body.get("question") or "").strip()
    if not q:
        return JSONResponse({"error": "question required"}, status_code=400)
    return JSONResponse(case_search(q))


@app.post("/api/judicial")
async def api_judicial(req: Request):
    body = await req.json()
    q = (body.get("question") or "").strip()
    if not q:
        return JSONResponse({"error": "question required"}, status_code=400)
    return JSONResponse({"results": judicial_search(q, body.get("limit", 6))})


@app.get("/api/health")
def health():
    return {"status": "ok", "case_id": CASE_ID}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--port", type=int, default=8895)
    ap.add_argument("--host", default="127.0.0.1")
    args = ap.parse_args()
    print(f"Судебный полигон: http://{args.host}:{args.port}")
    uvicorn.run(app, host=args.host, port=args.port, log_level="warning")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())