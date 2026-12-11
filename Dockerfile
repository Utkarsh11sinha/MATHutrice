# The image the application runs from: built once per commit by the deploy job
# in .github/workflows/architecture.yml, and run unchanged in staging and then
# in production. It holds the code and its locked dependencies, and no setting:
# each environment passes its own at run time. Locally:
#
#     docker build -t mathutrice .
#     docker run --env-file .env -p 8000:8000 mathutrice
#
# .env.example lists every setting the application reads.
FROM python:3.14.7-slim

# uv installs the versions in uv.lock, as it does on a contributor's machine.
COPY --from=ghcr.io/astral-sh/uv:0.12.21 /uv /bin/uv

# The base image already is the Python in .python-version, so uv must not
# download another one.
ENV UV_PYTHON_DOWNLOADS=never \
    UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    PYTHONUNBUFFERED=1

WORKDIR /app

# Dependencies get a layer of their own, so a commit that changes only the code
# rebuilds only the last layers. The dev group (tach, pytest) is left out.
COPY pyproject.toml uv.lock .python-version ./
RUN uv sync --locked --no-dev --no-install-project

COPY mathutrice ./mathutrice
RUN uv sync --locked --no-dev

# At run time the application writes uploaded PDFs to mathutrice/rag_documents
# and, with DATABASE_URL=sqlite:///./mathutrice.db, the SQLite file to /app.
# The process owns those two directories and nothing else.
RUN useradd --system --no-create-home app \
    && mkdir -p mathutrice/rag_documents \
    && chown app /app mathutrice/rag_documents
USER app

ENV PATH="/app/.venv/bin:$PATH"

# The commit this image is built from (`--build-arg REVISION=<sha>`). The app
# sends it back in the X-Revision header, so the deploy can tell that the new
# image answers, not the previous one. Last, so the layers above stay cached.
ARG REVISION=unknown
ENV REVISION=$REVISION

# One process: uvicorn. The app's lifespan starts the hourly
# cleanup_old_conversations scheduler inside it, as a local run does.
# `exec` makes uvicorn PID 1, so it receives the stop signal and shuts down
# cleanly.
EXPOSE 8000
CMD ["sh", "-c", "exec uvicorn mathutrice.app:app --host 0.0.0.0 --port \"${PORT:-8000}\""]
