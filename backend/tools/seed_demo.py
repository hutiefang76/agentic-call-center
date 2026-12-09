"""
E-02 演示数据一键入库。

把 sample_data/demo_catalog/ 下的 3 个文件登记为 Document 并复用正式入库链路
（解析→清洗→分块→BGE 向量化→BM25），保证与前端上传行为一致。

用法：
    python backend/tools/seed_demo.py            # 追加/覆盖同名演示文档
    python backend/tools/seed_demo.py --missing-only  # 跳过已完成的演示文档
    python backend/tools/seed_demo.py --reset    # 先清空 documents/chunks 再灌
"""
from __future__ import annotations

import argparse
import asyncio
import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "backend"))

from sqlalchemy import delete, inspect, select  # noqa: E402

from agentic_call_center.core.config import get_settings  # noqa: E402
from agentic_call_center.db.base import AsyncSessionLocal, engine  # noqa: E402
from agentic_call_center.db.models import Chunk, Document, gen_uuid  # noqa: E402
from agentic_call_center.services import vector_store  # noqa: E402
from agentic_call_center.services.rag.ingest import UPLOAD_DIR, run_ingest  # noqa: E402
from agentic_call_center.utils.file_utils import stored_name  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
CATALOG_DIR = ROOT / "sample_data" / "demo_catalog"
FILES = [
    ("商品参数表.csv", "param"),
    ("商品详情文案.md", "prose"),
    ("售后FAQ.md", "faq"),
]


async def reset_documents() -> None:
    async with AsyncSessionLocal() as db:
        docs = (await db.execute(select(Document))).scalars().all()
        if get_settings().vector_enabled:
            for doc in docs:
                vector_store.delete_by_doc(doc.id)
        await db.execute(delete(Chunk))
        await db.execute(delete(Document))
        await db.commit()
    print(f"reset: removed {len(docs)} documents")


async def seed(*, missing_only: bool = False) -> None:
    completed = set()
    if missing_only:
        async with AsyncSessionLocal() as db:
            result = await db.execute(
                select(Document.orig_name, Document.doc_type).where(
                    Document.status == "completed",
                    Document.orig_name.in_([name for name, _ in FILES]),
                )
            )
            completed = {(name, doc_type) for name, doc_type in result}

    UPLOAD_DIR.mkdir(parents=True, exist_ok=True)
    for name, doc_type in FILES:
        if (name, doc_type) in completed:
            print(f"skip {name} ({doc_type}): already completed")
            continue
        src = CATALOG_DIR / name
        if not src.exists():
            raise SystemExit(f"missing file: {src}（先运行 backend/tools/generate_catalog.py）")
        ext = src.suffix.lstrip(".")
        doc_id = gen_uuid()
        stored = stored_name(doc_id, ext)
        shutil.copyfile(src, UPLOAD_DIR / stored)
        async with AsyncSessionLocal() as db:
            db.add(Document(
                id=doc_id,
                orig_name=name,
                filename=stored,
                file_path=stored,
                file_type=ext,
                size=src.stat().st_size,
                doc_type=doc_type,
                status="uploaded",
            ))
            await db.commit()
        print(f"ingest {name} ({doc_type}) ...", end=" ", flush=True)
        await run_ingest(doc_id)
        async with AsyncSessionLocal() as db:
            doc = await db.get(Document, doc_id)
            print(f"{doc.status} chunks={doc.chunk_count}")
            if doc.status != "completed":
                raise SystemExit(f"ingest failed: {doc.error_msg}")


async def main() -> None:
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--reset", action="store_true", help="清空 documents/chunks 后重建")
    mode.add_argument("--missing-only", action="store_true", help="跳过已完成的演示文档")
    args = parser.parse_args()

    async with engine.connect() as conn:
        tables = await conn.run_sync(lambda sync_conn: inspect(sync_conn).get_table_names())
    if "documents" not in tables:
        raise SystemExit("数据库尚未初始化，请先在项目根目录运行：python -m alembic -c backend/migrations/alembic.ini upgrade head")
    if args.reset:
        await reset_documents()
    await seed(missing_only=args.missing_only)
    await engine.dispose()
    print("done")


if __name__ == "__main__":
    asyncio.run(main())
