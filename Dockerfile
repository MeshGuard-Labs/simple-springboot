# Multi-stage build for this Maven project: Maven runs inside the image, so
# nothing but Docker is needed on the machine doing the deploy.
#
#   cd ../cloud-in-ten && make up APP_DIR=../simple-springboot
#
# If Maven Central is slow or blocked, add a mirror:
#   make up APP_DIR=../simple-springboot \
#     DOCKER_BUILD_ARGS="--build-arg MAVEN_MIRROR=https://maven.aliyun.com/repository/public"

ARG JDK_IMAGE=eclipse-temurin:21-jdk
ARG JRE_IMAGE=eclipse-temurin:21-jre
ARG MAVEN_MIRROR=https://repo1.maven.org/maven2

FROM ${JDK_IMAGE} AS build
WORKDIR /src

# Written to settings.xml rather than passed as -D so transitive plugin
# resolution uses the same mirror.
RUN mkdir -p /root/.m2 \
 && printf '<settings><mirrors><mirror><id>mirror</id><mirrorOf>central</mirrorOf><url>%s</url></mirror></mirrors></settings>' "$MAVEN_MIRROR" > /root/.m2/settings.xml

# Dependencies first: this layer stays cached as long as pom.xml is unchanged.
COPY pom.xml .
RUN --mount=type=cache,target=/root/.m2/repository mvn -B -q -DskipTests dependency:go-offline

COPY src ./src
# grep -v original skips the Spring Boot repackage leftover (.jar.original).
RUN --mount=type=cache,target=/root/.m2/repository mvn -B -q -DskipTests package \
 && cp "$(ls target/*.jar | grep -v 'original' | head -1)" /src/app.jar

FROM ${JRE_IMAGE}

RUN groupadd --system app && useradd --system --gid app --no-create-home app

WORKDIR /app
COPY --from=build /src/app.jar /app/app.jar

# MaxRAMPercentage reads the cgroup limit, which this module sets to the task
# memory. ExitOnOutOfMemoryError turns a blown heap into a restart instead of a
# process that answers nothing.
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError -XX:+UseSerialGC"

USER app
EXPOSE 8080

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
