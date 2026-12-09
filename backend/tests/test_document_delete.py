"""文档删除回归测试（Issue #1）：Lite 不依赖 Chroma、BM25/商品目录同步失效。"""
from types import SimpleNamespace

import pytest
import pytest_asyncio
from sqlalchemy import delete, select

from agentic_call_center.api.v1 import documents as documents_mod
from agentic_call_center.db.base import AsyncSessionLocal, Base, engine
from agentic_call_center.db.compat import is_sqlite
from agentic_call_center.db.models import Chunk, Document
from agentic_call_center.services.agent.catalog import get_catalog
from agentic_call_center.services.bm25_index import Bm25Index, bm25_index
from agentic_call_center.services.rag.ingest import rebuild_bm25_index

pytestmark = pytest.mark.skipif(
    not is_sqlite(str(engine.url)),
    reason="删除同步测试依赖 SQLite（Lite/CI 环境）",
)

DOC_ID = "test-doc-delete-0001"
CHUNK_ID = "test-chunk-delete-0001"
PRODUCT_NAME = "测试商品 ZQ-9"


class FakeDB:
    """只实现 delete_document 用到的最小会话接口"""

    def __init__(self, doc):
        self.doc = doc
        self.deleted = []
        self.commits = 0

    async def get(self, model, pk):
        return self.doc

    async def execute(self, _stmt):
        return SimpleNamespace(all=lambda: [(CHUNK_ID,)])

    async def delete(self, obj):
        self.deleted.append(obj)

    async def commit(self):
        self.commits += 1


@pytest_asyncio.fixture
async def seeded_doc():
    """写入一份参数表文档并构建 BM25 / 商品目录"""
    async with engine.begin() as conn:
        await conn.run_sync(Base.metadata.create_all)
    async with AsyncSessionLocal() as session:
        await session.execute(delete(Chunk).where(Chunk.doc_id == DOC_ID))
        await session.execute(delete(Document).where(Document.id == DOC_ID))
        session.add(Document(
            id=DOC_ID,
            filename="test-delete.md",
            orig_name="测试参数表.md",
            file_path="test-delete.md",
            file_type="md",
            size=123,
            doc_type="param",
            status="completed",
            progress=100,
            chunk_count=1,
        ))
        await session.flush()  # 无 ORM 关系时需显式先写 documents，满足外键
        chunks = [
            (CHUNK_ID, f"商品ID: PZQ9\n名称: {PRODUCT_NAME}\n型号代码: ZQ9TEST\n价格: 100", "param"),
            # BM25 的 IDF 需要语料 > 2 篇才有正分，补两条无关分块
            ("test-chunk-filler-0002", "退货运费由买家承担，质量问题除外。", "faq"),
            ("test-chunk-filler-0003", "订单发货后通常 48 小时内可查询物流。", "prose"),
        ]
        for seq, (cid, text, chunk_type) in enumerate(chunks):
            session.add(Chunk(
                id=cid,
                doc_id=DOC_ID,
                seq=seq,
                text=text,
                chunk_type=chunk_type,
                meta={"product_id": "PZQ9", "doc_name": "测试参数表.md"} if chunk_type == "param" else {},
                char_len=len(text),
            ))
        await session.commit()

    await rebuild_bm25_index()
    from agentic_call_center.services.agent.catalog import refresh_catalog

    await refresh_catalog()

    assert any(cid == CHUNK_ID for cid, _ in bm25_index.search("ZQ9TEST", k=5))
    record, _ = get_catalog().resolve(PRODUCT_NAME)
    assert record is not None
    yield
    # 清理（删除接口正常路径已清空；失败时兜底）
    async with AsyncSessionLocal() as session:
        await session.execute(delete(Chunk).where(Chunk.doc_id == DOC_ID))
        await session.execute(delete(Document).where(Document.id == DOC_ID))
        await session.commit()


@pytest.mark.asyncio
async def test_lite_delete_skips_vector_and_syncs_bm25_catalog(seeded_doc, monkeypatch):
    """Lite 模式删除：不加载 Chroma，且 BM25/商品目录立即失效"""

    def must_not_call(*_args, **_kwargs):
        raise AssertionError("Lite 模式不应触碰向量库")

    monkeypatch.setattr(documents_mod.vector_store, "delete_by_doc", must_not_call)
    monkeypatch.setattr(
        documents_mod, "get_settings", lambda: SimpleNamespace(vector_enabled=False)
    )

    async with AsyncSessionLocal() as session:
        message = await documents_mod.delete_document(
            DOC_ID, _=SimpleNamespace(id=1), db=session
        )

    assert message == {"message": "删除成功"}
    assert not any(cid == CHUNK_ID for cid, _ in bm25_index.search("ZQ9TEST", k=5))
    assert bm25_index.get_doc(CHUNK_ID) is None
    assert bm25_index.get_doc("test-chunk-filler-0002") is None
    record, _ = get_catalog().resolve(PRODUCT_NAME)
    assert record is None
    assert get_catalog().size() == 0

    async with AsyncSessionLocal() as session:
        left = (
            await session.execute(select(Chunk.id).where(Chunk.doc_id == DOC_ID))
        ).all()
    assert left == []


@pytest.mark.asyncio
async def test_vector_cleanup_failure_does_not_block_delete(monkeypatch):
    """向量清理异常只记日志：DB 删除仍成功，索引同步仍执行"""
    calls = {"rebuild": 0, "catalog": 0}

    def boom_doc(_doc_id):
        raise RuntimeError("chroma unavailable")

    async def fake_rebuild():
        calls["rebuild"] += 1

    async def fake_refresh():
        calls["catalog"] += 1

    monkeypatch.setattr(documents_mod.vector_store, "delete_by_doc", boom_doc)
    monkeypatch.setattr(documents_mod, "rebuild_bm25_index", fake_rebuild)
    monkeypatch.setattr(documents_mod, "refresh_catalog", fake_refresh)
    monkeypatch.setattr(
        documents_mod, "get_settings", lambda: SimpleNamespace(vector_enabled=True)
    )

    doc = SimpleNamespace(id=DOC_ID, filename="not-exists.md")
    db = FakeDB(doc)
    message = await documents_mod.delete_document(DOC_ID, _=SimpleNamespace(id=1), db=db)

    assert message == {"message": "删除成功"}
    assert db.deleted == [doc]
    assert db.commits == 1
    assert calls == {"rebuild": 1, "catalog": 1}


def test_bm25_targeted_remove():
    """定向移除：被删 chunk 立即不可检索（即使全量重建尚未发生）"""
    idx = Bm25Index()
    idx.rebuild([
        ("c1", "商品ID: P001\n名称: 星河 X5 智能手机", {"doc_name": "参数表.csv"}),
        ("c2", "Q：支持退货吗？\nA：支持。", {"doc_name": "FAQ.md"}),
    ])
    assert idx.remove(["c1"]) == 1
    assert idx.get_doc("c1") is None
    assert idx.search("星河 X5", k=5) == []
    # 仅剩 1 篇时 BM25 的 IDF 会为 0，故只校验剩余文档与索引规模
    assert idx.get_doc("c2") is not None
    assert idx.size() == 1
