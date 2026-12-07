"""Эмбеддинги multilingual-e5-small на CPU. Видеокарта занята vLLM, этот процесс её не трогает."""

import os
from contextlib import asynccontextmanager
from typing import AsyncIterator

from fastapi import Depends, FastAPI, Header, HTTPException
from pydantic import BaseModel
from fastembed import TextEmbedding
from fastembed.common.model_description import ModelSource, PoolingType

MODEL = os.environ.get("EMBED_MODEL", "intfloat/multilingual-e5-small")
MODEL_FILE = os.environ.get("EMBED_MODEL_FILE", "onnx/model_O4.onnx")
API_KEY = os.environ.get("VLLM_API_KEY", "")
DIM = 384

_model: TextEmbedding | None = None


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
    global _model
    if not API_KEY or API_KEY == "change-me":
        raise RuntimeError("Задайте VLLM_API_KEY. Значение change-me сервер не примет.")
    TextEmbedding.add_custom_model(
        model=MODEL,
        pooling=PoolingType.MEAN,
        normalization=True,
        sources=ModelSource(hf=MODEL),
        dim=DIM,
        model_file=MODEL_FILE,
        additional_files=[
            "onnx/config.json",
            "onnx/tokenizer.json",
            "onnx/tokenizer_config.json",
            "onnx/special_tokens_map.json",
            "onnx/sentencepiece.bpe.model",
        ],
    )
    # providers фиксирует CPU. Иначе FastEmbed при Device.AUTO может занять ту же видеокарту, что и vLLM.
    _model = TextEmbedding(
        model_name=MODEL,
        cache_dir=os.environ.get("HF_HOME") or None,
        threads=os.cpu_count() or 4,
        providers=["CPUExecutionProvider"],
    )
    yield


app = FastAPI(title="embed", lifespan=lifespan)


class EmbedRequest(BaseModel):
    input: str | list[str]
    model: str = MODEL


class EmbedItem(BaseModel):
    index: int
    embedding: list[float]


class EmbedResponse(BaseModel):
    data: list[EmbedItem]
    model: str


def require_key(authorization: str = Header(default="")) -> None:
    token = authorization.removeprefix("Bearer ").strip()
    if token != API_KEY:
        raise HTTPException(status_code=401, detail="неверный ключ")


@app.get("/health")
async def health() -> dict[str, str | int]:
    if _model is None:
        raise HTTPException(status_code=503, detail="модель ещё грузится")
    return {"status": "ok", "model": MODEL, "dim": DIM}


@app.post("/embeddings", response_model=EmbedResponse)
async def embeddings(body: EmbedRequest, _: None = Depends(require_key)) -> EmbedResponse:
    """Считает векторы. Префикс query/passage добавляет оркестратор, не этот сервис."""
    if _model is None:
        raise HTTPException(status_code=503, detail="модель ещё грузится")
    texts = [body.input] if isinstance(body.input, str) else list(body.input)
    if not texts or any(not isinstance(item, str) or not item.strip() for item in texts):
        raise HTTPException(status_code=422, detail="пустой текст")
    vectors = [vector.tolist() for vector in _model.embed(texts)]
    if len(vectors) != len(texts) or any(len(vector) != DIM for vector in vectors):
        raise HTTPException(status_code=502, detail="неожиданный размер вектора")
    return EmbedResponse(
        data=[EmbedItem(index=index, embedding=vector) for index, vector in enumerate(vectors)],
        model=MODEL,
    )
