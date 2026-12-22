ARG OPENC3_DEPENDENCY_REGISTRY=docker.io
ARG OPENC3_REGISTRY=docker.io
ARG OPENC3_NAMESPACE=openc3inc
ARG OPENC3_TAG=latest
ARG OPENC3_NODE_IMAGE=openc3-node
ARG OPENC3_BASE_IMAGE=openc3-base

# Setup our node build image
FROM ${OPENC3_REGISTRY}/${OPENC3_NAMESPACE}/${OPENC3_NODE_IMAGE}:${OPENC3_TAG} AS openc3-frontend-tmp

# Set work dir to start building the plugins
WORKDIR /openc3/plugins/
USER root

# Copy in all the package.json files so we can pnpm install everything
COPY ./plugins/*.json ./
COPY ./plugins/*.yaml ./
COPY ./plugins/packages/openc3-tool-base/*.json packages/openc3-tool-base/
COPY ./plugins/packages/openc3-cosmos-ontologies/*.json packages/openc3-cosmos-ontologies/
COPY ./plugins/packages/openc3-cosmos-tool-admin/*.json packages/openc3-cosmos-tool-admin/
COPY ./plugins/packages/openc3-cosmos-tool-bucketexplorer/*.json packages/openc3-cosmos-tool-bucketexplorer/
COPY ./plugins/packages/openc3-cosmos-tool-cmdsender/*.json packages/openc3-cosmos-tool-cmdsender/
COPY ./plugins/packages/openc3-cosmos-tool-cmdtlmserver/*.json packages/openc3-cosmos-tool-cmdtlmserver/
COPY ./plugins/packages/openc3-cosmos-tool-dashboards/*.json packages/openc3-cosmos-tool-dashboards/
COPY ./plugins/packages/openc3-cosmos-tool-dataextractor/*.json packages/openc3-cosmos-tool-dataextractor/
COPY ./plugins/packages/openc3-cosmos-tool-dataviewer/*.json packages/openc3-cosmos-tool-dataviewer/
COPY ./plugins/packages/openc3-cosmos-tool-iframe/*.json packages/openc3-cosmos-tool-iframe/
COPY ./plugins/packages/openc3-cosmos-tool-handbooks/*.json packages/openc3-cosmos-tool-handbooks/
COPY ./plugins/packages/openc3-cosmos-tool-limitsmonitor/*.json packages/openc3-cosmos-tool-limitsmonitor/
COPY ./plugins/packages/openc3-cosmos-tool-packetviewer/*.json packages/openc3-cosmos-tool-packetviewer/
COPY ./plugins/packages/openc3-cosmos-tool-scriptrunner/*.json packages/openc3-cosmos-tool-scriptrunner/
COPY ./plugins/packages/openc3-cosmos-tool-tablemanager/*.json packages/openc3-cosmos-tool-tablemanager/
COPY ./plugins/packages/openc3-cosmos-tool-tlmgrapher/*.json packages/openc3-cosmos-tool-tlmgrapher/
COPY ./plugins/packages/openc3-cosmos-tool-tlmviewer/*.json packages/openc3-cosmos-tool-tlmviewer/
COPY ./plugins/packages/openc3-js-common/ packages/openc3-js-common/
COPY ./plugins/packages/openc3-vue-common/ packages/openc3-vue-common/
COPY ./plugins/packages/openc3-cosmos-demo/*.json packages/openc3-cosmos-demo/

ARG NPM_URL=https://registry.npmjs.org
RUN pnpm config set registry ${NPM_URL}
RUN pnpm config set fetch-timeout 600000
RUN pnpm install --frozen-lockfile --ignore-scripts

# COVERAGE_BUILD=1 makes every vite build emit sourcemaps so the Playwright
# tests can map V8 coverage back to original sources (see the tool
# vite.config.js files). Leave at 0 for production images - the maps
# roughly triple the tool bundle footprint.
ARG COVERAGE_BUILD=0
ENV COVERAGE_BUILD=${COVERAGE_BUILD}

# Build @openc3/js-common and @openc3/vue-common
RUN pnpm build:common

# docker-package-build.sh relocks each plugin's uv.lock against PYPI_URL, which
# normally arrives as an ENV baked into the openc3-ruby base image. A build
# against a base image that did not see the current .env - a selective rebuild
# of just this image, or one pointed at a published openc3-node - would
# otherwise silently relock against public PyPI. Accept an explicit override;
# leaving it unset keeps whatever the base image carries. The ENV is inherited
# by every openc3-tmp* stage below, which is where the plugin builds run.
ARG PYPI_URL_OVERRIDE=
ENV PYPI_URL=${PYPI_URL_OVERRIDE:-$PYPI_URL}
ENV UV_DEFAULT_INDEX=${PYPI_URL%/}/simple
# Set when the PYPI_URL mirror is plain HTTP or has a self-signed certificate;
# docker-package-build.sh turns it into UV_INSECURE_HOST. An ENV is safe here
# because only the throwaway openc3-tmp* stages inherit it - the final image
# starts from the base image and copies their output.
ARG OPENC3_PYPI_ALLOW_INSECURE=
ENV OPENC3_PYPI_ALLOW_INSECURE=${OPENC3_PYPI_ALLOW_INSECURE}

# Copy in helper scripts for building
COPY ./plugins/docker-package-build.sh ./plugins/eslint.config.mjs ./
RUN chmod +x ./docker-package-build.sh

FROM openc3-frontend-tmp AS openc3-tmp1
COPY ./plugins/packages/openc3-tool-base/ packages/openc3-tool-base/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-tool-base"]

# Build standard ontologies
COPY ./plugins/packages/openc3-cosmos-ontologies/ packages/openc3-cosmos-ontologies/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-ontologies"]

# Build admin tool
COPY ./plugins/packages/openc3-cosmos-tool-admin/ packages/openc3-cosmos-tool-admin/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-admin"]

# Build bucketexplorer tool
COPY ./plugins/packages/openc3-cosmos-tool-bucketexplorer/ packages/openc3-cosmos-tool-bucketexplorer/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-bucketexplorer"]

# Build cmdsender tool
COPY ./plugins/packages/openc3-cosmos-tool-cmdsender/ packages/openc3-cosmos-tool-cmdsender/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-cmdsender"]

# Build cmdtlmserver tool
FROM openc3-frontend-tmp AS openc3-tmp2
COPY ./plugins/packages/openc3-cosmos-tool-cmdtlmserver/ packages/openc3-cosmos-tool-cmdtlmserver/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-cmdtlmserver"]

# Build tablemanager tool
COPY ./plugins/packages/openc3-cosmos-tool-tablemanager/ packages/openc3-cosmos-tool-tablemanager/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-tablemanager"]

# Build dataextractor tool
COPY ./plugins/packages/openc3-cosmos-tool-dataextractor/ packages/openc3-cosmos-tool-dataextractor/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-dataextractor"]

# Build dataviewer tool
COPY ./plugins/packages/openc3-cosmos-tool-dataviewer/ packages/openc3-cosmos-tool-dataviewer/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-dataviewer"]

# Build iframe tool
FROM openc3-frontend-tmp AS openc3-tmp3
COPY ./plugins/packages/openc3-cosmos-tool-iframe/ packages/openc3-cosmos-tool-iframe/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-iframe"]

# Build handbooks tool
COPY ./plugins/packages/openc3-cosmos-tool-handbooks/ packages/openc3-cosmos-tool-handbooks/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-handbooks"]

# Build limitsmonitor tool
COPY ./plugins/packages/openc3-cosmos-tool-limitsmonitor/ packages/openc3-cosmos-tool-limitsmonitor/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-limitsmonitor"]

# Build packetviewer tool
COPY ./plugins/packages/openc3-cosmos-tool-packetviewer/ packages/openc3-cosmos-tool-packetviewer/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-packetviewer"]

# Build tlmgrapher tool
FROM openc3-frontend-tmp AS openc3-tmp4
COPY ./plugins/packages/openc3-cosmos-tool-tlmgrapher/ packages/openc3-cosmos-tool-tlmgrapher/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-tlmgrapher"]

# Build tlmviewer tool
COPY ./plugins/packages/openc3-cosmos-tool-tlmviewer/ packages/openc3-cosmos-tool-tlmviewer
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-tlmviewer"]

# Build dashboards tool
COPY ./plugins/packages/openc3-cosmos-tool-dashboards/ packages/openc3-cosmos-tool-dashboards/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-dashboards"]

# Build scriptrunner tool
COPY ./plugins/packages/openc3-cosmos-tool-scriptrunner/ packages/openc3-cosmos-tool-scriptrunner/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-scriptrunner"]

# Build demo config
COPY ./plugins/packages/openc3-cosmos-demo/ packages/openc3-cosmos-demo/
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-demo"]

FROM ${OPENC3_REGISTRY}/${OPENC3_NAMESPACE}/${OPENC3_BASE_IMAGE}:${OPENC3_TAG} AS base
FROM openc3-frontend-tmp AS openc3-tmp5

# Build docs tool
COPY --from=base /openc3 /openc3/
COPY --from=docs . /openc3/openc3-cosmos-tool-docs/
WORKDIR /openc3/openc3-cosmos-tool-docs/scripts
RUN ruby generate_docs_from_yaml.rb PLUGIN
WORKDIR /openc3/openc3-cosmos-tool-docs
RUN pnpm install --frozen-lockfile --ignore-scripts
RUN ["/openc3/plugins/docker-package-build.sh", "openc3-cosmos-tool-docs", "/openc3/openc3-cosmos-tool-docs"]

FROM ${OPENC3_REGISTRY}/${OPENC3_NAMESPACE}/${OPENC3_BASE_IMAGE}:${OPENC3_TAG}

# Switch back to openc3 user for copies
USER ${USER_ID}:${GROUP_ID}
# Copy in gems, pnpm lock files, and common code
COPY --from=openc3-tmp1 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/gems/* /openc3/plugins/gems/
COPY --from=openc3-tmp2 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/gems/* /openc3/plugins/gems/
COPY --from=openc3-tmp3 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/gems/* /openc3/plugins/gems/
COPY --from=openc3-tmp4 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/gems/* /openc3/plugins/gems/
COPY --from=openc3-tmp5 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/gems/* /openc3/plugins/gems/
COPY --from=openc3-tmp5 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/openc3-cosmos-tool-docs/pnpm-lock.yaml /openc3/openc3-cosmos-tool-docs/pnpm-lock.yaml
# Merge the plugin UV wheel caches warmed by docker-package-build.sh into the
# baked seed this image already inherits from openc3-base (core's own wheels).
# Without this the warmed wheels die with the throwaway build stage and the
# runtime offline install (uvinstall) misses on any plugin that pins a version
# core doesn't (e.g. demo numpy 2.4.6).
#
# Copied from EVERY build stage rather than just the one with a Python plugin
# today (openc3-tmp4 / openc3-cosmos-demo): docker-package-build.sh always
# creates /openc3/uv_cache_plugins, so a stage with no Python plugins
# contributes an empty directory, and adding a Python plugin to any stage is
# covered without editing this file. verify-uv-cache.sh below fails the build
# if that ever stops being true.
#
# Do NOT add `uv cache prune --ci` to shrink these layers - it deletes exactly
# the pre-built wheels the offline install depends on.
COPY --from=openc3-tmp1 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/uv_cache_plugins/ /openc3/uv_cache/
COPY --from=openc3-tmp2 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/uv_cache_plugins/ /openc3/uv_cache/
COPY --from=openc3-tmp3 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/uv_cache_plugins/ /openc3/uv_cache/
COPY --from=openc3-tmp4 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/uv_cache_plugins/ /openc3/uv_cache/
COPY --from=openc3-tmp5 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/uv_cache_plugins/ /openc3/uv_cache/
COPY --from=openc3-frontend-tmp --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/packages/openc3-js-common/ /openc3/plugins/packages/openc3-js-common/
COPY --from=openc3-frontend-tmp --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/packages/openc3-vue-common/ /openc3/plugins/packages/openc3-vue-common/
COPY --from=openc3-tmp1 --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/packages/openc3-tool-base/ /openc3/plugins/packages/openc3-tool-base/
COPY --from=openc3-frontend-tmp --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/pnpm-lock.yaml /openc3/plugins/pnpm-lock.yaml
COPY --from=openc3-frontend-tmp --chown=${IMAGE_USER}:${IMAGE_GROUP} /openc3/plugins/pnpm-workspace.yaml /openc3/plugins/pnpm-workspace.yaml
# Copy in other necessary code/config for the container
COPY --chown=${IMAGE_USER}:${IMAGE_GROUP} ./init.sh ./verify-uv-cache.sh /openc3/

# Fail the build if any shipped plugin gem cannot install its Python
# dependencies from the baked cache with no network. Catches a build stage
# whose warmed wheels never made it into the copies above - which otherwise only
# surfaces as a failed plugin install in an air-gapped cluster.
RUN /openc3/verify-uv-cache.sh

CMD [ "/openc3/init.sh" ]
