import Foundation

/// The tables of `createCurrentTables` that hold the project's structure, retrieval index and architecture views.
extension SemanticSchema {
    /// Structure-first index (C4/arc42): modules, symbols, relations, generated artifacts and full-text search.
    static let structureTables: [String] = [
        // V1: Structure-First Tables (C4/arc42)
        // Modules: directories as logical units
        """
            CREATE TABLE IF NOT EXISTS modules (
                module_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                path TEXT NOT NULL UNIQUE,
                parent_module_id TEXT,
                level INTEGER NOT NULL DEFAULT 0,
                description TEXT,
                file_count INTEGER DEFAULT 0,
                FOREIGN KEY (parent_module_id) REFERENCES modules(module_id) ON DELETE CASCADE
            )
        """,
        // Symbols: headings, definitions, links, code blocks found by parsing
        """
            CREATE TABLE IF NOT EXISTS symbols (
                symbol_id TEXT PRIMARY KEY,
                module_id TEXT,
                document_id TEXT,
                name TEXT NOT NULL,
                kind TEXT NOT NULL,
                line_start INTEGER,
                line_end INTEGER,
                context TEXT,
                FOREIGN KEY (module_id) REFERENCES modules(module_id) ON DELETE CASCADE,
                FOREIGN KEY (document_id) REFERENCES documents(document_id) ON DELETE CASCADE
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_symbols_doc ON symbols(document_id)",
        "CREATE INDEX IF NOT EXISTS idx_symbols_module ON symbols(module_id)",
        "CREATE INDEX IF NOT EXISTS idx_symbols_kind ON symbols(kind)",
        // Structural relations: deterministic links between modules/docs
        """
            CREATE TABLE IF NOT EXISTS struct_relations (
                relation_id TEXT PRIMARY KEY,
                source_id TEXT NOT NULL,
                target_id TEXT NOT NULL,
                type TEXT NOT NULL,
                source_doc TEXT,
                evidence TEXT
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_srel_source ON struct_relations(source_id)",
        "CREATE INDEX IF NOT EXISTS idx_srel_target ON struct_relations(target_id)",
        "CREATE INDEX IF NOT EXISTS idx_srel_type ON struct_relations(type)",
        // Artifacts: generated content (summaries, diagrams, ADRs)
        """
            CREATE TABLE IF NOT EXISTS artifacts (
                artifact_id TEXT PRIMARY KEY,
                module_id TEXT,
                kind TEXT NOT NULL,
                content TEXT NOT NULL,
                created_at INTEGER NOT NULL,
                model_used TEXT
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_artifacts_module ON artifacts(module_id)",
        // FTS5 full-text search index
        """
            CREATE VIRTUAL TABLE IF NOT EXISTS fts_documents USING fts5(
                document_id,
                title,
                content,
                tokenize='porter unicode61'
            )
        """,
    ]

    /// Hybrid retrieval and citations, change plans and GraphRAG communities.
    static let retrievalTables: [String] = [
        // V2: Hybrid Retrieval + Citations
        // Chunks for embedding (split documents into ~500 char pieces)
        """
            CREATE TABLE IF NOT EXISTS chunks (
                chunk_id TEXT PRIMARY KEY,
                document_id TEXT NOT NULL,
                text TEXT NOT NULL,
                char_start INTEGER,
                char_end INTEGER,
                embedding_file TEXT,
                FOREIGN KEY (document_id) REFERENCES documents(document_id) ON DELETE CASCADE
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_chunks_doc ON chunks(document_id)",
        // Quality attributes (arc42)
        """
            CREATE TABLE IF NOT EXISTS quality_tags (
                tag_id TEXT PRIMARY KEY,
                module_id TEXT,
                attribute TEXT NOT NULL,
                value TEXT NOT NULL DEFAULT 'unknown',
                source_artifact_id TEXT,
                FOREIGN KEY (module_id) REFERENCES modules(module_id) ON DELETE CASCADE
            )
        """,
        // Citations linking artifacts to source documents
        """
            CREATE TABLE IF NOT EXISTS citations (
                citation_id TEXT PRIMARY KEY,
                artifact_id TEXT NOT NULL,
                document_id TEXT NOT NULL,
                line_start INTEGER,
                line_end INTEGER,
                quote_text TEXT
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_citations_artifact ON citations(artifact_id)",
        // V3: Implementation + GraphRAG (tables created early)
        // Change plans
        """
            CREATE TABLE IF NOT EXISTS change_plans (
                plan_id TEXT PRIMARY KEY,
                module_id TEXT,
                description TEXT NOT NULL,
                steps_json TEXT,
                status TEXT DEFAULT 'draft',
                created_at INTEGER NOT NULL
            )
        """,
        // GraphRAG communities
        """
            CREATE TABLE IF NOT EXISTS communities (
                community_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                module_ids_json TEXT,
                summary TEXT,
                level INTEGER DEFAULT 0
            )
        """,
    ]

    /// Nodes of the architecture views (ArchitectureStore); their later columns are added right after.
    static let architectureNodeTables: [String] = [
        // Architecture views (ArchitectureStore)
        """
            CREATE TABLE IF NOT EXISTS arch_nodes (
                view TEXT NOT NULL,
                id TEXT NOT NULL,
                parent_id TEXT,
                kind TEXT NOT NULL,
                name TEXT NOT NULL,
                path TEXT,
                language TEXT,
                loc INTEGER NOT NULL DEFAULT 0,
                files INTEGER NOT NULL DEFAULT 0,
                summary TEXT,
                role TEXT,
                tech TEXT,
                signature TEXT,
                summary_signature TEXT,
                component TEXT,
                tags_json TEXT,
                PRIMARY KEY (view, id)
            )
        """,
    ]

    /// Edges, coverage, metrics, reviews and metadata of the architecture views.
    static let architectureTables: [String] = [
        """
            CREATE TABLE IF NOT EXISTS arch_edges (
                view TEXT NOT NULL,
                source TEXT NOT NULL,
                target TEXT NOT NULL,
                kind TEXT NOT NULL,
                weight INTEGER NOT NULL DEFAULT 1,
                label TEXT,
                PRIMARY KEY (view, source, target, kind)
            )
        """,
        """
            CREATE TABLE IF NOT EXISTS arch_coverage (
                node_id TEXT PRIMARY KEY,
                status TEXT NOT NULL,
                docs_json TEXT NOT NULL DEFAULT '[]'
            )
        """,
        """
            CREATE TABLE IF NOT EXISTS arch_metrics (
                node_id TEXT PRIMARY KEY,
                json TEXT NOT NULL
            )
        """,
        """
            CREATE TABLE IF NOT EXISTS arch_reviews (
                diff_hash TEXT PRIMARY KEY,
                json TEXT NOT NULL,
                created_at INTEGER NOT NULL
            )
        """,
        """
            CREATE TABLE IF NOT EXISTS arch_meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            )
        """,
        // user_version replaces this table, which no release ever wrote a row to.
        "DROP TABLE IF EXISTS applied_migrations",
    ]
}
