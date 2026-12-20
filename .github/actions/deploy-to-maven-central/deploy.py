"""deploy.py ZIP VERSION NAME: uploads a zip of pack-maven-repository unchanged to the Central Portal and waits until Maven Central has published it.

The user token of the Portal comes from MAVEN_CENTRAL_USERNAME and MAVEN_CENTRAL_TOKEN in the environment, never from the command line, and is never printed.
Before the upload, every POM of the zip is looked up: if all are published already, nothing is uploaded, and if only some are, it fails, because a second
upload of the same version would be refused and the first one has to be looked at in the Portal. NAME is the name of the deployment in the Portal.

The Portal is https://central.sonatype.com unless MAVEN_CENTRAL_PORTAL says otherwise; that, POLL_SECONDS and POLL_TIMEOUT_SECONDS are there for the tests.
The Portal's answers are printed so that the runner cannot take any line of them for a workflow command."""
import base64
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
import zipfile
from pathlib import Path

POM = re.compile(r"(?P<group>[A-Za-z0-9._-]+(?:/[A-Za-z0-9._-]+)+)/(?P<artifact>[A-Za-z0-9._-]+)/(?P<version>[A-Za-z0-9._-]+)/(?P=artifact)-(?P=version)\.pom")
DEPLOYMENT_ID = re.compile(r"[A-Za-z0-9-]{1,100}")
WAITING = {"PENDING", "VALIDATING", "VALIDATED", "PUBLISHING"}
FAILED_POLLS_ALLOWED = 5  # in a row, so that a short outage of the Portal during the long wait does not lose a deployment that is going well
RERUN = ('Once the cause is gone, use "Re-run failed jobs" of this run, or start it from the tag: gh workflow run <workflow> --ref v<version> '
         '-f version=<version> -f nextVersion=<any>. Both deploy the same zip.')


def fail(message):
    sys.exit(f"::error::{message}")


def safe(value):
    """A value from outside, for a message: repr shows line breaks as \\n, and ##[ is broken up, so it cannot be a workflow command."""
    return repr(value).replace("##[", "# [")


def show(text):
    """Prints an answer of the Portal. Every line starts with |, so it is no ::command, and ##[ is broken up, so it is no ##[command either."""
    for line in str(text).splitlines() or [""]:
        print(f"  | {line.replace('##[', '# [')}")


def summary(*lines):
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a", encoding="utf-8") as file:
            file.write("\n".join(lines) + "\n")


class NoRedirects(urllib.request.HTTPRedirectHandler):
    """A redirect is an answer like any other status: following it would send the token to another address, and turn the upload into a GET."""

    def redirect_request(self, *arguments):
        return None


OPENER = urllib.request.build_opener(NoRedirects())


class Portal:
    def __init__(self, base, username, token):
        self.base = base.rstrip("/")
        # The value of the header exists only here, and only in the requests.
        self.authorization = "Bearer " + base64.b64encode(f"{username}:{token}".encode()).decode()

    def request(self, method, path, query, body=None, content_type=None, timeout=60):
        """Returns the status and the body. An HTTP error is an answer too; only a failed connection raises OSError."""
        request = urllib.request.Request(f"{self.base}{path}?{urllib.parse.urlencode(query)}", data=body, method=method)
        request.add_header("Authorization", self.authorization)
        request.add_header("Accept", "application/json, text/plain")
        if content_type:
            request.add_header("Content-Type", content_type)
        try:
            with OPENER.open(request, timeout=timeout) as response:
                return response.status, response.read().decode("utf-8", "replace")
        except urllib.error.HTTPError as error:
            return error.code, error.read().decode("utf-8", "replace")

    def published(self, group, artifact, version):
        """True or False, from GET /api/v1/publisher/published. Anything else stops the deploy before it uploads anything.

        Sonatype's public docs do not have this endpoint. JReleaser 1.27.0 asks it the same way before its upload (MavenCentralAPI.published, with the
        groupId of the POM's path as namespace) and reads {"published": <boolean>} (PublishedStatus). JReleaser takes an answer without the field for
        false; this takes it for an error. A 404 or any other error stops both before the upload."""
        query = {"namespace": group, "name": artifact, "version": version}
        for attempt in range(3):
            # The values come from paths that match POM, which allows no character that could make a workflow command, so they are printed as they are.
            asked = f"GET /api/v1/publisher/published?{urllib.parse.urlencode(query)}"
            try:
                status, body = self.request("GET", "/api/v1/publisher/published", query)
                got = f"HTTP {status}"
            except OSError as error:
                status, body, got = None, repr(error), f"no connection, {type(error).__name__}"
            if status == 200:
                try:
                    answer = json.loads(body)
                except ValueError:
                    answer = None
                if isinstance(answer, dict) and isinstance(answer.get("published"), bool):
                    print(f"  {asked}: HTTP 200, published {json.dumps(answer['published'])}")
                    return answer["published"]
            if (status is not None and status < 500 and status != 429) or attempt == 2:
                print(f"  {asked}: {got}, not an answer")
                break
            print(f"  {asked}: {got}, asking again in {2 ** attempt} s")
            time.sleep(2 ** attempt)
        show(body)
        fail(f"the Portal did not say whether {group}:{artifact}:{version} is published (HTTP {status}), so nothing was uploaded. {RERUN}")

    def upload(self, zip_path, name):
        """Never repeated: after an error the Portal may have the deployment anyway, and a second one of the same version would fail."""
        content = zip_path.read_bytes()
        boundary = uuid.uuid4().hex
        while boundary.encode() in content:
            boundary = uuid.uuid4().hex
        body = b"".join([
            f'--{boundary}\r\nContent-Disposition: form-data; name="bundle"; filename="{zip_path.name}"\r\n'.encode(),
            b"Content-Type: application/octet-stream\r\n\r\n",
            content,
            f"\r\n--{boundary}--\r\n".encode(),
        ])
        try:
            status, answer = self.request("POST", "/api/v1/publisher/upload", {"name": name, "publishingType": "AUTOMATIC"}, body,
                                          f"multipart/form-data; boundary={boundary}", timeout=600)
        except OSError as error:
            status, answer = None, repr(error)
        deployment_id = answer.strip()
        if status not in (200, 201) or not DEPLOYMENT_ID.fullmatch(deployment_id):
            show(answer)
            fail(f"the upload failed (HTTP {status}). Look in the Portal (https://central.sonatype.com/publishing/deployments) whether a deployment of "
                 f"{name} exists; drop it there if it failed. {RERUN}")
        return deployment_id

    def status(self, deployment_id):
        """The answer of POST /api/v1/publisher/status and None, or None and what was wrong if the Portal did not answer properly."""
        try:
            status, body = self.request("POST", "/api/v1/publisher/status", {"id": deployment_id})
        except OSError as error:
            return None, f"no connection, {type(error).__name__}"
        if status != 200:
            return None, f"HTTP {status}"
        try:
            answer = json.loads(body)
        except ValueError:
            answer = None
        if isinstance(answer, dict) and isinstance(answer.get("deploymentState"), str):
            return answer, None
        return None, "HTTP 200 without a deploymentState"


def poms_of(zip_path, version):
    """The coordinates of every POM in the zip, from their paths, which pack-maven-repository has checked against the POMs."""
    try:
        names = zipfile.ZipFile(zip_path).namelist()
    except (OSError, zipfile.BadZipFile):
        fail(f"{zip_path} is not a readable zip")
    found = []
    for name in names:
        if name.endswith(".pom"):
            match = POM.fullmatch(name)
            if not match or match["version"] != version:
                fail(f"{safe(name)}: not a POM of version {version!r} in the Maven layout")
            found.append((match["group"].replace("/", "."), match["artifact"], version))
    if not found:
        fail("the zip has no POM")
    return sorted(found)


def main(zip_path, version, name):
    username, token = os.environ.get("MAVEN_CENTRAL_USERNAME", ""), os.environ.get("MAVEN_CENTRAL_TOKEN", "")
    if not username or not token:
        fail("MAVEN_CENTRAL_USERNAME and MAVEN_CENTRAL_TOKEN have to be set, to the user token of the Central Portal")
    poms = poms_of(zip_path, version)
    portal = Portal(os.environ.get("MAVEN_CENTRAL_PORTAL", "https://central.sonatype.com"), username, token)
    interval, limit = float(os.environ.get("POLL_SECONDS", "30")), float(os.environ.get("POLL_TIMEOUT_SECONDS", "3600"))

    print(f"Asking the Portal whether the {len(poms)} POMs of version {version} are published already")
    published = [coordinates for coordinates in poms if portal.published(*coordinates)]
    if len(published) == len(poms):
        print(f"All {len(poms)} POMs of version {version} are already on Maven Central, nothing to upload")
        summary(f"Maven Central: all {len(poms)} POMs of version {version} were already published, nothing was uploaded.")
        return
    if published:
        fail(f"only {len(published)} of the {len(poms)} POMs of version {version} are on Maven Central, among them {':'.join(published[0])}, and "
             f"{':'.join(sorted(set(poms) - set(published))[0])} is not. Look at the deployments of {name} in the Portal "
             "(https://central.sonatype.com/publishing/deployments) before anything else; nothing was uploaded")

    deployment_id = portal.upload(zip_path, name)
    print(f"Uploaded {zip_path.name} with {len(poms)} POMs as deployment {deployment_id}. Waiting until Maven Central has published it, which takes"
          f" several minutes; asking the Portal every {interval:g} s, for at most {limit:.0f} s")
    summary(f"Maven Central: deployment `{deployment_id}` of {name}, {len(poms)} POMs.")
    started = time.monotonic()
    deadline = started + limit
    failed_polls, state = 0, None
    while True:
        answer, problem = portal.status(deployment_id)
        elapsed = f"{time.monotonic() - started:.0f} s after the upload"
        if answer is None:
            failed_polls += 1
            print(f"Deployment {deployment_id}: no proper answer from the Portal ({problem}), {elapsed}, {failed_polls} in a row")
            if failed_polls > FAILED_POLLS_ALLOWED:
                fail(f"the Portal did not answer about deployment {deployment_id} {failed_polls} times in a row. {RERUN}")
        else:
            failed_polls = 0
            state = answer["deploymentState"]
            print(f"Deployment {deployment_id}: {state if re.fullmatch(r'[A-Z_]{1,30}', state) else safe(state)}, {elapsed}")
            if state == "PUBLISHED":
                summary("Final state: PUBLISHED.")
                print(f"Maven Central has published version {version}")
                return
            if state == "FAILED":
                show(json.dumps(answer.get("errors"), indent=2))
                summary("Final state: FAILED, the errors are in the log.")
                fail(f"the Portal refused deployment {deployment_id}, see its errors above. Drop the deployment in the Portal "
                     "(https://central.sonatype.com/publishing/deployments). This zip cannot be published as it is")
            if state not in WAITING:
                summary("Final state: unknown.")
                fail(f"deployment {deployment_id} is in a state that this script does not know, {safe(state)}. Look at it in the Portal")
        if time.monotonic() + interval > deadline:  # state is None or one of WAITING here
            summary(f"Final state: still {state or 'unknown'} after {limit:.0f} s.")
            fail(f"deployment {deployment_id} was still {state or 'without an answer'} after {limit:.0f} s. {RERUN} The new attempt asks first whether the version is published "
                 "and uploads nothing if it is")
        time.sleep(interval)


if __name__ == "__main__":
    # Each line at once, also when the output is a pipe as on the runner, so that the long wait shows its progress while it happens.
    sys.stdout.reconfigure(line_buffering=True)
    if len(sys.argv) != 4:
        fail("usage: deploy.py ZIP VERSION NAME")
    main(Path(sys.argv[1]), sys.argv[2], sys.argv[3])
