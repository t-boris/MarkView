import Foundation

/// The tables of `createCurrentTables` that hold documents and what was extracted or compiled from them.
extension SemanticSchema {
    /// Projects, their documents, the blocks of those documents and the block compilation cache.
    static let documentTables: [String] = [
        // Projects
        """
            CREATE TABLE IF NOT EXISTS projects (
                project_id TEXT PRIMARY KEY,
                project_name TEXT NOT NULL,
                root_path TEXT NOT NULL UNIQUE,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                dde_version TEXT,
                schema_version TEXT NOT NULL,
                config_json TEXT
            )
        """,
        // Documents
        """
            CREATE TABLE IF NOT EXISTS documents (
                document_id TEXT PRIMARY KEY,
                project_id TEXT NOT NULL,
                file_path TEXT NOT NULL,
                file_name TEXT NOT NULL,
                file_ext TEXT NOT NULL,
                file_mtime INTEGER,
                file_size_bytes INTEGER,
                content_hash TEXT NOT NULL,
                frontmatter_json TEXT,
                language TEXT,
                status TEXT DEFAULT 'active',
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                UNIQUE(project_id, file_path),
                FOREIGN KEY (project_id) REFERENCES projects(project_id) ON DELETE CASCADE
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_documents_project ON documents(project_id)",
        // Blocks
        """
            CREATE TABLE IF NOT EXISTS blocks (
                block_id TEXT PRIMARY KEY,
                document_id TEXT NOT NULL,
                parent_block_id TEXT,
                block_kind TEXT NOT NULL,
                heading_path_json TEXT NOT NULL,
                anchor TEXT,
                order_index INTEGER NOT NULL,
                line_start INTEGER,
                line_end INTEGER,
                raw_markdown TEXT NOT NULL,
                plain_text TEXT,
                text_hash TEXT NOT NULL,
                semantic_hash TEXT,
                compile_status TEXT DEFAULT 'stale',
                last_compiled_at INTEGER,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                FOREIGN KEY (document_id) REFERENCES documents(document_id) ON DELETE CASCADE,
                FOREIGN KEY (parent_block_id) REFERENCES blocks(block_id) ON DELETE CASCADE
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_blocks_document ON blocks(document_id)",
        "CREATE INDEX IF NOT EXISTS idx_blocks_doc_order ON blocks(document_id, order_index)",
        "CREATE INDEX IF NOT EXISTS idx_blocks_text_hash ON blocks(text_hash)",
        // Block compilation cache
        """
            CREATE TABLE IF NOT EXISTS block_compilation_cache (
                block_id TEXT PRIMARY KEY,
                text_hash TEXT NOT NULL,
                semantic_hash TEXT,
                extracted_entities_json TEXT,
                extracted_claims_json TEXT,
                extracted_relations_json TEXT,
                cache_created_at INTEGER NOT NULL,
                cache_updated_at INTEGER NOT NULL,
                FOREIGN KEY (block_id) REFERENCES blocks(block_id) ON DELETE CASCADE
            )
        """,
    ]

    /// Entities, claims, their relations and history, diagnostics and the AI jobs.
    static let knowledgeTables: [String] = [
        // Entities
        """
            CREATE TABLE IF NOT EXISTS entities (
                entity_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                type TEXT NOT NULL,
                canonical_name TEXT NOT NULL,
                aliases_json TEXT,
                attributes_json TEXT,
                description TEXT,
                status TEXT DEFAULT 'active',
                source_file TEXT,
                source_block_id TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_entities_canonical ON entities(canonical_name)",
        "CREATE INDEX IF NOT EXISTS idx_entities_type ON entities(type)",
        // Claims
        """
            CREATE TABLE IF NOT EXISTS claims (
                claim_id TEXT PRIMARY KEY,
                type TEXT NOT NULL,
                subject_entity_id TEXT,
                predicate TEXT,
                object TEXT,
                object_entity_id TEXT,
                source_file TEXT NOT NULL,
                source_block_id TEXT NOT NULL,
                raw_text TEXT,
                status TEXT DEFAULT 'proposed',
                confidence REAL DEFAULT 0.5,
                authority_level TEXT,
                superseded_by TEXT,
                scope_kind TEXT DEFAULT 'global',
                scope_value TEXT,
                temporal_context_id TEXT,
                effective_from TEXT,
                effective_to TEXT,
                evidence_block_ids_json TEXT,
                created_at INTEGER NOT NULL,
                updated_at INTEGER NOT NULL,
                FOREIGN KEY (subject_entity_id) REFERENCES entities(entity_id) ON DELETE SET NULL,
                FOREIGN KEY (source_block_id) REFERENCES blocks(block_id) ON DELETE CASCADE,
                FOREIGN KEY (temporal_context_id) REFERENCES temporal_contexts(temporal_context_id) ON DELETE SET NULL
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_claims_block ON claims(source_block_id)",
        "CREATE INDEX IF NOT EXISTS idx_claims_entity ON claims(subject_entity_id)",
        // Entity Relations
        """
            CREATE TABLE IF NOT EXISTS entity_relations (
                relation_id TEXT PRIMARY KEY,
                source_id TEXT NOT NULL,
                target_id TEXT NOT NULL,
                type TEXT NOT NULL,
                source_file TEXT,
                source_block_id TEXT,
                confidence REAL DEFAULT 0.5,
                created_at INTEGER NOT NULL
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_relations_source ON entity_relations(source_id)",
        "CREATE INDEX IF NOT EXISTS idx_relations_target ON entity_relations(target_id)",
        // Temporal Contexts
        """
            CREATE TABLE IF NOT EXISTS temporal_contexts (
                temporal_context_id TEXT PRIMARY KEY,
                label TEXT NOT NULL,
                kind TEXT NOT NULL,
                order_index INTEGER DEFAULT 0,
                start_time TEXT,
                end_time TEXT,
                parent_temporal_context_id TEXT,
                FOREIGN KEY (parent_temporal_context_id) REFERENCES temporal_contexts(temporal_context_id) ON DELETE SET NULL
            )
        """,
        // Transitions
        """
            CREATE TABLE IF NOT EXISTS transitions (
                transition_id TEXT PRIMARY KEY,
                entity_id TEXT NOT NULL,
                from_state TEXT NOT NULL,
                to_state TEXT NOT NULL,
                from_temporal_context_id TEXT,
                to_temporal_context_id TEXT,
                preconditions_json TEXT,
                postconditions_json TEXT,
                rollback_strategy TEXT,
                trigger TEXT,
                evidence_block_ids_json TEXT,
                FOREIGN KEY (entity_id) REFERENCES entities(entity_id) ON DELETE CASCADE
            )
        """,
        // Diagnostics
        """
            CREATE TABLE IF NOT EXISTS diagnostics (
                diagnostic_id TEXT PRIMARY KEY,
                type TEXT NOT NULL,
                severity TEXT NOT NULL,
                message TEXT NOT NULL,
                explanation TEXT,
                document_id TEXT NOT NULL,
                block_id TEXT,
                claim_ids_json TEXT,
                entity_ids_json TEXT,
                suggested_fix TEXT,
                is_suppressed INTEGER DEFAULT 0,
                created_at INTEGER NOT NULL,
                FOREIGN KEY (document_id) REFERENCES documents(document_id) ON DELETE CASCADE
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_diagnostics_doc ON diagnostics(document_id)",
        // AI Jobs
        """
            CREATE TABLE IF NOT EXISTS ai_jobs (
                job_id TEXT PRIMARY KEY,
                job_type TEXT NOT NULL,
                priority TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                document_id TEXT,
                block_ids_json TEXT,
                input_hash TEXT NOT NULL,
                model_policy TEXT,
                privacy_mode TEXT NOT NULL,
                result_ref TEXT,
                error_state TEXT,
                created_at INTEGER NOT NULL,
                started_at INTEGER,
                completed_at INTEGER,
                retry_count INTEGER DEFAULT 0,
                cost_tokens INTEGER
            )
        """,
        "CREATE INDEX IF NOT EXISTS idx_ai_jobs_hash ON ai_jobs(input_hash)",
        "CREATE INDEX IF NOT EXISTS idx_ai_jobs_status ON ai_jobs(status)",
    ]

    /// Compile profiles, jobs and artifacts, document templates, completeness and the recompute graph.
    static let compilationTables: [String] = [
        // Compile profiles
        """
            CREATE TABLE IF NOT EXISTS compile_profiles (
                profile_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                audience TEXT,
                required_claim_types_json TEXT,
                required_entity_types_json TEXT,
                section_order_json TEXT,
                strictness TEXT DEFAULT 'moderate',
                language TEXT DEFAULT 'en'
            )
        """,
        // Compile jobs
        """
            CREATE TABLE IF NOT EXISTS compile_jobs (
                compile_job_id TEXT PRIMARY KEY,
                profile_id TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending',
                created_at INTEGER NOT NULL,
                completed_at INTEGER,
                FOREIGN KEY (profile_id) REFERENCES compile_profiles(profile_id) ON DELETE CASCADE
            )
        """,
        // Compile artifacts
        """
            CREATE TABLE IF NOT EXISTS compile_artifacts (
                artifact_id TEXT PRIMARY KEY,
                compile_job_id TEXT NOT NULL,
                artifact_kind TEXT NOT NULL,
                section_key TEXT,
                content TEXT NOT NULL,
                content_hash TEXT,
                source_block_ids_json TEXT,
                source_claim_ids_json TEXT,
                created_at INTEGER NOT NULL,
                FOREIGN KEY (compile_job_id) REFERENCES compile_jobs(compile_job_id) ON DELETE CASCADE
            )
        """,
        // Document templates
        """
            CREATE TABLE IF NOT EXISTS document_templates (
                template_id TEXT PRIMARY KEY,
                name TEXT NOT NULL,
                description TEXT,
                sections_json TEXT,
                required_claim_types_json TEXT,
                required_entity_types_json TEXT
            )
        """,
        // Completeness evaluations
        """
            CREATE TABLE IF NOT EXISTS completeness_evaluations (
                evaluation_id TEXT PRIMARY KEY,
                document_id TEXT NOT NULL,
                template_id TEXT,
                structural_score REAL,
                semantic_score REAL,
                overall_score REAL,
                missing_parts_json TEXT,
                evaluated_at INTEGER NOT NULL,
                FOREIGN KEY (document_id) REFERENCES documents(document_id) ON DELETE CASCADE
            )
        """,
        // Recompute graph nodes
        """
            CREATE TABLE IF NOT EXISTS recompute_nodes (
                node_id TEXT PRIMARY KEY,
                node_type TEXT NOT NULL,
                is_dirty INTEGER DEFAULT 0,
                last_computed_at INTEGER
            )
        """,
        // Recompute graph edges
        """
            CREATE TABLE IF NOT EXISTS recompute_edges (
                edge_id TEXT PRIMARY KEY,
                source_node_id TEXT NOT NULL,
                target_node_id TEXT NOT NULL,
                edge_type TEXT NOT NULL,
                FOREIGN KEY (source_node_id) REFERENCES recompute_nodes(node_id) ON DELETE CASCADE,
                FOREIGN KEY (target_node_id) REFERENCES recompute_nodes(node_id) ON DELETE CASCADE
            )
        """,
    ]

    /// Usage totals, one row that persists across sessions.
    static let usageTables: [String] = [
        // Usage tracking — persists across sessions
        """
            CREATE TABLE IF NOT EXISTS usage_stats (
                id INTEGER PRIMARY KEY CHECK (id = 1),
                total_input_tokens INTEGER NOT NULL DEFAULT 0,
                total_output_tokens INTEGER NOT NULL DEFAULT 0,
                total_jobs INTEGER NOT NULL DEFAULT 0,
                total_cost_cents REAL NOT NULL DEFAULT 0.0
            )
        """,
        // Ensure single row exists
        "INSERT OR IGNORE INTO usage_stats (id, total_input_tokens, total_output_tokens, total_jobs, total_cost_cents) VALUES (1, 0, 0, 0, 0.0)",
    ]
}
