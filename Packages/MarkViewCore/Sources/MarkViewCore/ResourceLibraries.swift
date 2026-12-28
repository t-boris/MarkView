import Foundation

/// The libraries whose use says what a piece of code touches: a model, a database, a cache, or a program it starts.
///
/// A library is known by the exact name its ecosystem registers it under (the npm package, the Python module, the Go
/// import path, the crate, the Swift module, the C header, the gem), never by a part of a name. A new library is one
/// more name in its list here.
enum ResourceLibraries {
    enum Ecosystem: Hashable, Sendable { case script, python, go, rust, swift, c, ruby }

    /// Starting a program is not a resource of its own: it says "a model" when the program is an assistant's.
    static let program = -1

    struct Library: Sendable {
        let resource: Int
        let name: String
        /// Only these exports of the library say it: `functools` is not a cache, its `lru_cache` is.
        var only: Set<String> = []
        /// What a file names once it has the library, where an import binds no name of its own (Swift, C, Ruby).
        var exports: Set<String> = []
        /// The prefix every function of a C library carries (`sqlite3_`).
        var prefix: String?
        /// The name a Go package is used under when it is not the last part of its import path.
        var local: String?
    }

    /// The libraries registered under `name`, or under the nearest name above it: `drizzle-orm/node-postgres` is
    /// `drizzle-orm`, `@ai-sdk/openai` belongs to the scope `@ai-sdk`, `google.genai.types` is `google.genai`.
    static func find(_ ecosystem: Ecosystem, _ name: String) -> [Library] {
        guard let table = tables[ecosystem] else { return [] }
        let separator: Character
        switch ecosystem {
        case .script, .go: separator = "/"
        case .python: separator = "."
        case .rust: separator = ":"
        case .swift, .c, .ruby: return table[name] ?? []
        }
        var parts = name.split(separator: separator, omittingEmptySubsequences: true)
        let joint = ecosystem == .rust ? "::" : String(separator)
        while !parts.isEmpty {
            if let found = table[parts.joined(separator: joint)] { return found }
            parts.removeLast()
        }
        return []
    }

    /// The crates whose paths say a resource wherever they are written (`sqlx::query(…)` needs no `use`).
    static let crates: [Library] = (tables[.rust] ?? [:]).values.flatMap { $0 }.filter { $0.only.isEmpty && !$0.name.contains("::") }

    /// The programs of the assistants that are run from a command line.
    static let assistantPrograms: Set<String> = [
        "claude", "codex", "gemini", "ollama", "aider", "llm", "cline", "agy", "opencode", "goose", "cursor-agent",
    ]

    /// The requests of the protocols assistants are spoken to with: the Agent Client Protocol's turn.
    static let assistantRequests: Set<String> = ["session/prompt"]

    /// The hosts model services answer on.
    static let modelHosts: Set<String> = [
        "api.openai.com", "api.anthropic.com", "generativelanguage.googleapis.com", "aiplatform.googleapis.com",
        "api.mistral.ai", "api.cohere.com", "api.cohere.ai", "api.groq.com", "api.x.ai", "api.deepseek.com",
        "openrouter.ai", "api.together.xyz", "api.perplexity.ai", "api.replicate.com", "api.fireworks.ai",
        "api-inference.huggingface.co", "router.huggingface.co",
    ]
    /// Hosts a service gives each customer or region a name under: the labels the name ends with, and where a
    /// service is named by its first label, that label.
    static let modelHostEndings: [[String]] = [["openai", "azure", "com"], ["cognitiveservices", "azure", "com"]]
    static let modelHostHeads: [(head: String, ending: [String])] = [("bedrock-runtime", ["amazonaws", "com"])]
    /// A model served on this computer: the port Ollama listens on.
    static let localModelPorts: Set<Int> = [11434]

    private static func list(_ resource: Int, _ names: [String]) -> [Library] { names.map { Library(resource: resource, name: $0) } }
    private static func exporting(_ resource: Int, _ pairs: [(String, [String])]) -> [Library] {
        pairs.map { Library(resource: resource, name: $0.0, exports: Set($0.1)) }
    }
    private static func partly(_ resource: Int, _ name: String, _ only: [String]) -> Library {
        Library(resource: resource, name: name, only: Set(only))
    }
    private static func named(_ resource: Int, _ name: String, _ local: String) -> Library {
        Library(resource: resource, name: name, local: local)
    }
    private static func prefixed(_ resource: Int, _ name: String, _ prefix: String) -> Library {
        Library(resource: resource, name: name, prefix: prefix)
    }

    private static let ai = LivingResources.ai, database = LivingResources.database, cache = LivingResources.cache

    private static let tables: [Ecosystem: [String: [Library]]] = [
        .script: script, .python: python, .go: go, .rust: rust, .swift: swift, .c: c, .ruby: ruby,
    ].mapValues { Dictionary(grouping: $0, by: \.name) }

    private static let script: [Library] = list(ai, [
        "openai", "@anthropic-ai/sdk", "@anthropic-ai/claude-agent-sdk", "@anthropic-ai/claude-code", "@anthropic-ai/bedrock-sdk",
        "@anthropic-ai/vertex-sdk", "@google/generative-ai", "@google/genai", "@mistralai/mistralai", "cohere-ai", "groq-sdk",
        "ollama", "replicate", "together-ai", "ai", "@ai-sdk", "langchain", "@langchain", "llamaindex", "@llamaindex",
        "@huggingface/inference", "@huggingface/transformers", "@xenova/transformers", "@aws-sdk/client-bedrock-runtime",
        "@azure/openai", "@openrouter/ai-sdk-provider",
    ]) + list(database, [
        "pg", "postgres", "mysql", "mysql2", "sqlite", "sqlite3", "better-sqlite3", "node:sqlite", "bun:sqlite", "mssql", "oracledb",
        "mongodb", "mongoose", "@prisma/client", "knex", "sequelize", "typeorm", "drizzle-orm", "kysely", "@mikro-orm/core",
        "@supabase/supabase-js", "@supabase/ssr", "firebase/firestore", "firebase-admin/firestore", "@google-cloud/firestore",
        "@neondatabase/serverless", "@planetscale/database", "@vercel/postgres", "@libsql/client", "@aws-sdk/client-dynamodb",
        "@aws-sdk/lib-dynamodb", "cassandra-driver", "neo4j-driver", "@elastic/elasticsearch", "dexie", "idb",
    ]) + list(cache, [
        "redis", "ioredis", "@upstash/redis", "@vercel/kv", "memcached", "memjs", "lru-cache", "node-cache", "keyv",
        "cache-manager", "quick-lru", "next/cache",
    ]) + [partly(cache, "react", ["cache"])] + list(program, [
        "child_process", "node:child_process", "execa", "zx", "cross-spawn",
    ])

    private static let python: [Library] = list(ai, [
        "openai", "anthropic", "google.generativeai", "google.genai", "vertexai", "mistralai", "cohere", "groq", "ollama",
        "replicate", "together", "litellm", "langchain", "langchain_core", "langchain_community", "langchain_openai",
        "langchain_anthropic", "langchain_google_genai", "langgraph", "llama_index", "transformers", "sentence_transformers",
        "huggingface_hub", "dspy", "instructor", "pydantic_ai", "autogen", "crewai", "semantic_kernel", "claude_agent_sdk",
        "claude_code_sdk",
    ]) + list(database, [
        "sqlite3", "aiosqlite", "psycopg", "psycopg2", "asyncpg", "pymysql", "MySQLdb", "mysql.connector", "aiomysql", "pyodbc",
        "oracledb", "cx_Oracle", "sqlalchemy", "sqlmodel", "peewee", "tortoise", "databases", "django.db", "pymongo", "motor",
        "duckdb", "cassandra", "neo4j", "elasticsearch", "clickhouse_driver", "clickhouse_connect", "snowflake.connector",
        "google.cloud.firestore", "google.cloud.bigquery", "supabase",
    ]) + list(cache, [
        "redis", "aioredis", "pymemcache", "memcache", "pylibmc", "cachetools", "diskcache", "aiocache", "flask_caching",
        "django.core.cache",
    ]) + [
        partly(cache, "functools", ["lru_cache", "cache", "cached_property"]),
        partly(program, "subprocess", ["run", "Popen", "call", "check_call", "check_output"]),
        partly(program, "os", ["system", "popen"]),
    ]

    private static let go: [Library] = [
        named(ai, "github.com/sashabaranov/go-openai", "openai"), named(ai, "github.com/openai/openai-go", "openai"),
        named(ai, "github.com/anthropics/anthropic-sdk-go", "anthropic"),
    ] + list(ai, [
        "github.com/google/generative-ai-go/genai", "google.golang.org/genai", "github.com/tmc/langchaingo", "github.com/ollama/ollama/api",
    ]) + list(database, [
        "database/sql", "github.com/jackc/pgx", "github.com/lib/pq", "github.com/go-sql-driver/mysql", "modernc.org/sqlite",
        "gorm.io/gorm", "gorm.io/driver", "github.com/jmoiron/sqlx", "go.mongodb.org/mongo-driver", "entgo.io/ent",
        "github.com/uptrace/bun", "cloud.google.com/go/firestore", "github.com/aws/aws-sdk-go-v2/service/dynamodb",
    ]) + [
        named(database, "github.com/mattn/go-sqlite3", "sqlite3"),
        named(cache, "github.com/redis/go-redis", "redis"), named(cache, "github.com/go-redis/redis", "redis"),
        named(cache, "github.com/patrickmn/go-cache", "cache"), named(cache, "github.com/hashicorp/golang-lru", "lru"),
    ] + list(cache, [
        "github.com/gomodule/redigo/redis", "github.com/bradfitz/gomemcache/memcache", "github.com/dgraph-io/ristretto",
        "github.com/allegro/bigcache", "github.com/coocood/freecache",
    ]) + list(program, ["os/exec"])

    private static let rust: [Library] = list(ai, [
        "async_openai", "openai_api_rs", "ollama_rs", "rig", "genai", "langchain_rust",
    ]) + list(database, [
        "sqlx", "diesel", "rusqlite", "tokio_postgres", "postgres", "mysql", "mysql_async", "mongodb", "sea_orm", "redb", "sled",
        "surrealdb",
    ]) + list(cache, ["redis", "moka", "cached", "lru", "memcache"]) + [partly(program, "std::process", ["Command"])]

    /// Foundation and the frameworks that pass it on: its cache classes and the class that starts a program.
    private static let foundation = ["Foundation", "AppKit", "Cocoa", "UIKit", "SwiftUI"]
    private static let swift: [Library] = exporting(ai, [
        ("OpenAI", ["OpenAI", "ChatQuery"]), ("SwiftOpenAI", ["OpenAIServiceFactory"]), ("SwiftAnthropic", ["AnthropicServiceFactory"]),
        ("GoogleGenerativeAI", ["GenerativeModel"]), ("FoundationModels", ["LanguageModelSession", "SystemLanguageModel"]),
    ]) + exporting(database, [
        ("GRDB", ["DatabaseQueue", "DatabasePool"]), ("SQLite", ["Connection"]), ("FMDB", ["FMDatabase", "FMDatabaseQueue"]),
        ("CoreData", ["NSManagedObjectContext", "NSPersistentContainer", "NSFetchRequest", "NSManagedObject"]),
        ("SwiftData", ["ModelContext", "ModelContainer", "FetchDescriptor"]), ("RealmSwift", ["Realm"]),
    ]) + [prefixed(database, "SQLite3", "sqlite3_")]
        + exporting(cache, foundation.map { ($0, ["NSCache", "URLCache"]) })
        + exporting(program, foundation.map { ($0, ["Process"]) })

    private static let c: [Library] = [
        prefixed(database, "sqlite3.h", "sqlite3_"), prefixed(database, "libpq-fe.h", "PQ"), prefixed(database, "mysql.h", "mysql_"),
        prefixed(cache, "memcached.h", "memcached_"),
    ] + exporting(cache, [("hiredis.h", ["redisConnect", "redisCommand", "redisContext"])])

    private static let ruby: [Library] = exporting(ai, [
        ("openai", ["OpenAI"]), ("anthropic", ["Anthropic"]), ("ruby_llm", ["RubyLLM"]), ("langchain", ["Langchain"]),
    ]) + exporting(database, [
        ("pg", ["PG"]), ("sqlite3", ["SQLite3"]), ("mysql2", ["Mysql2"]), ("active_record", ["ActiveRecord"]), ("sequel", ["Sequel"]),
        ("mongo", ["Mongo"]), ("mongoid", ["Mongoid"]),
    ]) + exporting(cache, [("redis", ["Redis"]), ("dalli", ["Dalli"])]) + exporting(program, [("open3", ["Open3"])])
}
