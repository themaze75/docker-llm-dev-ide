# Dockerfile — DEFAULT (vanilla) variant: the lean IDE, no language toolchains.
#
# Yes, this is intentionally one line. `FROM base` is resolved by compose via
# additional_contexts (service:ide-base) — the foundation in Dockerfile.base — so this
# builds ONLY through compose, not a bare `docker build`. This is what builds when
# IDE_DOCKERFILE is unset (the default). For the JVM stack set
# IDE_DOCKERFILE=Dockerfile.java-maven in .env (or point it at your own
# Dockerfile.<stack>, which likewise does `FROM base`). See DECISIONS.md ADR-011.
FROM base
