--- Render-verification suite for the Rust REST service archetype: each persistence variant lays out
--- correctly and is fully rendered, the hollow (None) rendering stays hollow, and every resource
--- library renders code that compiles.
---
--- Every rendering comes from `p6m.spec{}` + `p6m.render` — the shape harness — so the paths this
--- file expects are BUILT from the same identity the archetype was answered with, never spelled by
--- hand. A hand-spelled path list is how a scaffold file outlived the entity it was named for.
---
--- The BEHAVIORAL bar — CRUD through the production image, the platform env contract, health/
--- metrics/structured logs, both name shapes — lives in proofs/standards.prova.lua, which also owns
--- S10 CI parity. No host toolchain is invoked here (S8b).

local p6m = require("p6m")

local function spec_for(persistence)
  return p6m.spec{
    language = "rust", shape = "full", transport = "rest",
    project = "example-service", entity = "example", solution = "acme-platform",
    persistence = persistence, registry = "ghcr.io/acme",
  }
end

local function concat(...)
  local out = {}
  for _, list in ipairs({ ... }) do
    for _, x in ipairs(list) do out[#out + 1] = x end
  end
  return out
end

-- A crate's manifest and its library root, under `crates/{project_snake}_{suffix}`.
local function crate(s, suffix, extra)
  local dir = "crates/" .. s.id.project_snake .. "_" .. suffix .. "/"
  local out = { dir .. "Cargo.toml", dir .. "src/lib.rs" }
  for _, f in ipairs(extra or {}) do out[#out + 1] = dir .. f end
  return out
end

-- Every crate is named for the project (`crates/{project_snake}_*`), and the persistence crate's
-- entity migration is named for the entity's table — both come from the spec.
local function paths(s)
  local bin = "crates/" .. s.id.project_snake .. "_bin/"
  local persistence = "crates/" .. s.id.project_snake .. "_persistence/"
  return {
    base = concat({
      "Cargo.toml",
      ".cargo/config.toml",
      ".dockerignore",
      "Tiltfile",
      "xtask/Cargo.toml",
      bin .. "Cargo.toml",
      bin .. "src/main.rs",
      bin .. "src/settings.rs",
      bin .. "src/otel.rs",
      ".platform/docker/local/Dockerfile",
      ".platform/docker/prd/Dockerfile",
    }, crate(s, "core", { "src/routes.rs", "src/handlers.rs", "src/store.rs" })),
    persistence = {
      persistence .. "Cargo.toml",
      persistence .. "src/lib.rs",
      persistence .. "src/settings.rs",
      persistence .. "migrations/20240101000000_baseline.sql",
      persistence .. "migrations/20240102000000_" .. s.table_name .. ".sql",
      "tilt/database.Tiltfile",
    },
  }
end

for _, persistence in ipairs({ "PostgreSQL", "MySQL" }) do
  local s = spec_for(persistence)
  local f = paths(s)

  archetect.verify{
    name = s.label,
    source = ".",
    answers = s.answers,
    project_dir = s.project_dir,
    expected_files = concat(f.base, f.persistence),
    yaml_globs = { ".platform/kubernetes/**/*.yaml" },
  }
end

-- The hollow rendering stays hollow: no persistence crate, no migrations.
local none = spec_for("None")
local none_paths = paths(none)
local none_project = p6m.render(none)

archetect.verify(none_project, {
  name = none.label,
  project_dir = none.project_dir,
  expected_files = none_paths.base,
  absent_files = none_paths.persistence,
  yaml_globs = { ".platform/kubernetes/**/*.yaml" },
})

-- Containerized compile proof for the hollow variant (S8b): the persistence variants compile
-- inside the standards SUT image builds; None never boots there, so prove it compiles by building
-- its production image — build success IS the compile check, no boot needed.
prova.group(none.label .. ":image", { requires = { "docker" } }, function(g)
  g:test("production image builds from a clean render", function(t)
    local root = t:use(none_project):dir(none.project_dir)
    local image = docker.build{
      context = root.path,
      dockerfile = ".platform/docker/prd/Dockerfile",
    }
    t:expect(image, "built image"):never():is_nil()
  end)
end)

-- Every resource library, compiled (S8b). The persistence variants above boot in the standards SUT,
-- but cache, messaging and object storage are never selected there, so nothing else proves that
-- rust-resource-{redis,kafka,pulsar,s3,azure-blob} render crates that compile. Kafka and Pulsar
-- both render the `_messaging` crate, so two renders cover all seven libraries: each selects every
-- resource it can, and its production image build is the compile check (the bin crate depends on
-- every resource crate, so `cargo build -p {project_snake}_bin` compiles them all). Distinct
-- project names keep their render fixtures apart (the label names the dir).
  -- Open defects this proof found, so both cases stay at full strength as promises: each reports
  -- PROMISED while red and FAILS the moment its render compiles, until `promises` graduates to
  -- `proves`.
  --   * rust-resource-azure-blob: the storage_azure crate passes `&settings.account_key` (a
  --     `&String`) to `StorageCredentials::access_key`, which needs `Into<azure_core::auth::Secret>`;
  --     azure_storage 0.21 implements that for `String`/`&str`, not `&String` (E0277). Both renders
  --     select Azure Blob, so both fail on it.
  --   The Pulsar case also needed `protoc` for the `pulsar` crate's build script (prost-build);
  --   both Dockerfiles' builder stages now install protobuf-compiler, as rust-grpc's do.
  --   Graduation: once rust-resource-azure-blob-library's fix is released (its `v1` tag moves),
  --   both cases pass and their `promises` keys are dropped.
local FULL_RESOURCES = {
  { project = "kafka-service",  persistence = "PostgreSQL", messaging = "Kafka",  access = "produce",
    promises = "the Kafka render compiles: the Azure Blob crate passes a &String where Into<Secret> "
      .. "is needed (YP6M-5227)" },
  { project = "pulsar-service", persistence = "MySQL",      messaging = "Pulsar", access = "consume",
    promises = "the Pulsar render compiles: the Azure Blob crate passes a &String where"
      .. " Into<Secret> is needed (YP6M-5227)" },
}
for _, v in ipairs(FULL_RESOURCES) do
  local s = p6m.spec{
    language = "rust", shape = "full", transport = "rest",
    project = v.project, entity = "example", solution = "acme-platform",
    persistence = v.persistence, cache = "Redis", messaging = v.messaging,
    messaging_access = v.access, registry = "ghcr.io/acme",
    answers = { object_storage = { "S3", "Azure Blob" } }, required = {},
  }
  local project = p6m.render(s)

  archetect.verify(project, {
    name = s.label .. ":resources",
    project_dir = s.project_dir,
    expected_files = concat(
      crate(s, "persistence"),
      crate(s, "cache"),
      crate(s, "messaging"),
      crate(s, "storage_s3"),
      crate(s, "storage_azure")
    ),
  })

  prova.group(s.label .. ":resources-image", { requires = { "docker" } }, function(g)
    g:test("production image builds with " .. v.persistence .. ", Redis, " .. v.messaging
      .. ", S3 and Azure Blob", { promises = v.promises }, function(t)
      local root = t:use(project):dir(s.project_dir)
      local image = docker.build{
        context = root.path,
        dockerfile = ".platform/docker/prd/Dockerfile",
      }
      t:expect(image, "built image"):never():is_nil()
    end)
  end)
end
