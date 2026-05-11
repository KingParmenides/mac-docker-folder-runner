# Docker Folder Runner

Small macOS Swift executable for Sphinx bounty `2750`:
https://people.sphinx.chat/gobounties/id/2750

The app prompts the user to select a local folder, then runs a Docker container with that folder mounted into the container. The default placeholder container is `alpine:latest`; it lists the mounted folder and exits.

## Build

```sh
swift build -c release
```

The executable is created at:

```sh
.build/release/DockerFolderRunner
```

To build a simple `.app` bundle and zip:

```sh
./scripts/package_app.sh
```

The packaged app and zip are created under `dist/`.

Current proof artifact:

```text
dist/DockerFolderRunner-macOS.zip
SHA-256: 5d9eef08843e0d769a98fee5c6b17cded65ba37b6e5ed53e79301551a33d58fb
```

## Usage

Run the executable or packaged app. A folder picker appears. After a folder is selected, the app runs:

```sh
docker run --rm -v <selected-folder>:/workspace alpine:latest sh -c "echo 'Mounted folder:'; ls -la /workspace; echo; echo 'Container finished.'"
```

Docker Desktop must be installed and running. If `docker` is not in a standard path, set `DOCKER_PATH`:

```sh
DOCKER_PATH=/path/to/docker ./DockerFolderRunner
```

## Configure the Container

Copy `docker-runner.example.json` to `docker-runner.json` next to the executable or in the current working directory.

```json
{
  "image": "alpine:latest",
  "mountPath": "/workspace",
  "dockerArguments": [],
  "containerCommand": [
    "sh",
    "-c",
    "echo 'Mounted folder:'; ls -la /workspace; echo; echo 'Container finished.'"
  ]
}
```

To swap in a custom container, change `image` and `containerCommand`.

Example:

```json
{
  "image": "python:3.12-alpine",
  "mountPath": "/workspace",
  "dockerArguments": [],
  "containerCommand": [
    "python",
    "-c",
    "import os; print(os.listdir('/workspace'))"
  ]
}
```

You can also point to a config file explicitly:

```sh
DOCKER_FOLDER_RUNNER_CONFIG=/path/to/docker-runner.json ./DockerFolderRunner
```

## Dry Run

For verification without opening the folder picker or starting Docker:

```sh
.build/release/DockerFolderRunner --dry-run --folder .
```

To print the default config:

```sh
.build/release/DockerFolderRunner --print-default-config
```

## Verification Notes

- Release build passed with `swift build -c release`.
- Packaging passed with `./scripts/package_app.sh`.
- The app bundle was ad-hoc codesigned during packaging.
- Dry-run command generation passed.
- Zip contents and SHA-256 were inspected.
- Docker execution was not tested on this machine because Docker is not installed.
