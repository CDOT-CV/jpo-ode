FROM maven:3.9-eclipse-temurin-25-noble AS builder
LABEL org.opencontainers.image.authors="583114@bah.com"

WORKDIR /home

# Download the dependencies in their own layer, which depends only on the poms, so a source-only
# change reuses the cached layer instead of downloading every dependency again.  Add a module's
# pom here when adding a module to the root pom
COPY pom.xml ./
COPY jpo-ode-common/pom.xml jpo-ode-common/
COPY jpo-ode-plugins/pom.xml jpo-ode-plugins/
COPY jpo-ode-core/pom.xml jpo-ode-core/
COPY jpo-ode-svcs/pom.xml jpo-ode-svcs/
RUN mvn --batch-mode dependency:go-offline

# Copy the whole build context, so every build input (such as lombok.config) is included.
# .dockerignore leaves out build output, secrets and files the build doesn't use
COPY . .

# Build all the modules (the jpo-asn-pojos and FFMLib dependencies are pulled from Maven Central)
RUN mvn package -DskipTests

# Verify wire contracts and a real native decode using the classes produced by this builder.
# The artifact check and required smoke-test property prevent a missing Linux library from silently
# turning the native test into a skip.
RUN test -s /home/jpo-ode-svcs/target/libs/libasnapplication.so \
    && mvn -pl jpo-ode-svcs -am \
      -Dtest=SerializationContractTest,FfmlibNativeSmokeTest \
      -Dsurefire.failIfNoSpecifiedTests=false \
      -Dffmlib.smoke.required=true test

FROM eclipse-temurin:25-jre-noble

WORKDIR /home
ENV ODE_FFMLIB_NATIVE_LIBRARY_PATH=/home/libs

COPY --from=builder /home/jpo-ode-svcs/src/main/resources/application.yaml /home
COPY --from=builder /home/jpo-ode-svcs/src/main/resources/logback.xml /home
COPY --from=builder /home/jpo-ode-svcs/target/jpo-ode-svcs.jar /home
COPY --from=builder /home/jpo-ode-svcs/target/libs/libasnapplication.so /home/libs/libasnapplication.so
COPY ./scripts/startup_jpoode.sh /home

# Keep the configured Logback path aligned with the resource copied into this image.
RUN test -s /home/logback.xml \
    && grep -Fq -- '-Dlogback.configurationFile=/home/logback.xml' /home/startup_jpoode.sh

# Upgrade base image packages so cached base layers still get OS security fixes
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends openssh-server curl \
    && mkdir -p /run/sshd \
    && rm -rf /var/lib/apt/lists/*

ENTRYPOINT ["sh", "/home/startup_jpoode.sh"]
