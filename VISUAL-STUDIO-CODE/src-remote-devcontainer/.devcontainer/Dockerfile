FROM mambaorg/micromamba:2.10.0@sha256:e1476182cd40eb1f7c0cfae4adec9bfd78f3d7f05c61368306abfdc8939c1198 AS micromamba

FROM debian:13-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979

LABEL com.azure.containerizationassist.createdby="containerization-assist"
WORKDIR /workspace

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl git libstdc++6 util-linux \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --gid 57439 mambauser \
    && useradd --no-log-init --create-home --uid 57439 --gid 57439 --shell /bin/bash mambauser \
    && install -d -m 0750 -o mambauser -g mambauser /opt/conda /workspace /workspace/work

COPY --from=micromamba /bin/micromamba /usr/local/bin/micromamba
ENV MAMBA_ROOT_PREFIX=/opt/conda
ENV PATH=/opt/conda/bin:$PATH
USER mambauser
RUN micromamba install --yes --name base --override-channels --channel conda-forge \
        python=3.12 ipykernel jupyterlab \
    && micromamba run --name base python -m ipykernel install --prefix /opt/conda \
        --name src-devcontainer --display-name 'Python (SRC Dev Container)' \
    && micromamba clean --all --yes

HEALTHCHECK --interval=1m --timeout=5s CMD ["/opt/conda/bin/python", "-c", "import ipykernel"]
CMD ["sleep", "infinity"]
