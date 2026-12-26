# simple-springboot

A minimal Spring Boot service — one HTTP endpoint plus an actuator health check — packaged as a fat jar and as a container. It exists so the two deployment templates in [cloud-in-ten](https://github.com/MeshGuard-Labs/cloud-in-ten) have something real to run: ECS Fargate for the container path, EC2 with systemd for the jar path.

## Layout

```
src/main/java/dev/meshguardlabs/simple/Application.java   the application, single file
pom.xml                                                   Spring Boot 3.3.5, Java 21
Dockerfile                                                multi-stage, Maven inside the image
Dockerfile.runtime                                        wraps a jar you built locally
.github/workflows/ci.yml                                  mvn verify on pull requests
.github/workflows/deploy.yml                              build, upload to S3, refresh the ASG
```

The package is `dev.meshguardlabs.simple` — the organization name without its hyphen, then the repository name.

## Run it locally

```bash
java -version    # 21 required
mvn spring-boot:run
curl -s localhost:8080/
```

```
hello from <container-id>
```

The port is 8080 and can be overridden with `SERVER_PORT`, which is what the EC2 systemd unit sets.

| Endpoint | Purpose |
|---|---|
| `GET /` | Returns the hostname of the process serving the request |
| `GET /actuator/health` | Health check used by the load balancer in both templates |

## Build

```bash
mvn -B -DskipTests package
# target/simple-springboot-0.1.0.jar, 22 MB
```

`spring-boot-maven-plugin` also leaves a `*.jar.original` next to the fat jar; anything that copies "the jar" should skip it.

## Run it in a container

```bash
# multi-stage: Maven runs inside the image, no local JDK needed
docker build -t simple-springboot:local .
docker run --rm -p 8080:8080 --memory 1024m simple-springboot:local

# runtime-only: package locally, the image just wraps the jar
mvn -B -DskipTests package
docker build -f Dockerfile.runtime -t simple-springboot:local .
```

| File | Builds where | Base image pull | Use when |
|---|---|---|---|
| `Dockerfile` | inside the image | JDK + JRE, ~270 MB | CI, or a machine without a JDK |
| `Dockerfile.runtime` | on your machine | JRE only, ~90 MB | fast local loop after `mvn package` |

Behind a slow Maven Central:

```bash
docker build --build-arg MAVEN_MIRROR=https://maven.aliyun.com/repository/public -t simple-springboot:local .
```

`.dockerignore` keeps `target/` on purpose so `Dockerfile.runtime` can copy the jar. If you only use the multi-stage `Dockerfile`, add `target/` to it to keep the build context small.

## Deploy it

### Container on ECS Fargate

From the [cloud-in-ten](https://github.com/MeshGuard-Labs/cloud-in-ten) checkout, with this repository next to it:

```bash
cd ../cloud-in-ten
make up APP_DIR=../simple-springboot
make url
```

That creates the ECR repository, builds the image, pushes it, and applies the ECS service.

### Jar on EC2, deployed by CI

`.github/workflows/deploy.yml` runs on a version tag (`git tag v0.1.0 && git push --tags`) or when started by hand from the Actions tab — not on every push. Steps:

1. `mvn package`
2. assume an AWS role through OIDC — no stored access key
3. upload the jar to `s3://<bucket>/releases/<sha>/app.jar` and to `app/current.jar`
4. `aws autoscaling start-instance-refresh`, which replaces instances one at a time behind the load balancer

It needs these repository variables (Settings → Secrets and variables → Actions → Variables), all printed by `terraform output` in `cloud-in-ten/ec2`:

| Variable | From |
|---|---|
| `AWS_ROLE_ARN` | `deploy_role_arn` |
| `AWS_REGION` | `us-east-1` |
| `ARTIFACT_BUCKET` | `artifact_bucket` |
| `ARTIFACT_KEY` | `artifact_key` |
| `ASG_NAME` | `asg_name` |
| `APP_URL` | `url`, optional, enables the smoke test |

## Settings the templates need

| Variable | Value | Why |
|---|---|---|
| `container_port` | 8080 | matches the Spring Boot default |
| `health_check_path` | `/actuator/health` | actuator is included in `pom.xml` |
| `cpu` | 512 | 0.25 vCPU is enough to serve, not enough to start comfortably |
| `memory` | 1024 | see below |

A 512 MB task is not enough for Spring Boot. The container starts, the JVM reserves heap, and the task is killed during startup — which surfaces as a failing load balancer health check, not an obvious OOM.

## Why the JVM sees the right memory

The container definition in `cloud-in-ten` sets the container memory equal to the task memory, which gives the cgroup a real limit for `-XX:MaxRAMPercentage=75` to read. Verified with a 768 MB container limit: `MaxHeapSize = 603979776`, exactly 75%. Without that container-level limit the JVM sizes against the host and gets killed by the kernel instead.

## Startup time

Measured 2.5–3 seconds cold for this app, 8–20 seconds typical for a real application context. Fargate allows 60 seconds before health checks count, and the EC2 stack allows 120.

## License

MIT. See [LICENSE](LICENSE).
