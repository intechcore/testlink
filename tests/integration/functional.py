#!/usr/bin/env python3
"""Functional tests of a running TestLink: login, LDAP, XML-RPC, mail, migration.

test-integration.sh starts the stack and sets the environment:
BASE_URL, BADTLS_URL, MIGRATED_URL, MAILPIT_URL, ADMIN_SECRET, TL_DEVKEY,
DAVE_SECRET, ERIN_SECRET. Python standard library only.
"""

import base64
import http.cookiejar
import json
import os
import re
import socket
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import xmlrpc.client

BASE_URL = os.environ["BASE_URL"]
BADTLS_URL = os.environ["BADTLS_URL"]
MIGRATED_URL = os.environ["MIGRATED_URL"]
MAILPIT_URL = os.environ["MAILPIT_URL"]
ADMIN_SECRET = os.environ["ADMIN_SECRET"]
DEVKEY = os.environ["TL_DEVKEY"]
DAVE_SECRET = os.environ["DAVE_SECRET"]
ERIN_SECRET = os.environ["ERIN_SECRET"]

PHP_ERROR = re.compile(r"(Fatal error|Parse error|Uncaught|Warning:|Notice:|Deprecated:)")

results = {"pass": 0, "fail": 0}


def report(name, ok, detail=""):
    if ok:
        results["pass"] += 1
        print(f"  PASS: {name}")
    else:
        results["fail"] += 1
        print(f"  FAIL: {name}{': ' + detail if detail else ''}")


# The XML-RPC client has no timeout of its own: a hung request must not hang CI.
socket.setdefaulttimeout(60)


class Browser:
    """A cookie-keeping client for the TestLink web pages."""

    def __init__(self, base):
        self.base = base
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar())
        )

    def _open(self, path, data=None):
        # An HTTP error is an answer too: return it, so each check reports it.
        try:
            with self.opener.open(self.base + path, data=data, timeout=60) as resp:
                return resp.status, resp.headers, resp.read()
        except urllib.error.HTTPError as err:
            return err.code, err.headers, err.read()

    def get(self, path):
        return self._open(path)

    def post(self, path, fields):
        status, _, body = self._open(path, urllib.parse.urlencode(fields).encode())
        return status, body.decode("utf-8", "replace")

    def csrf(self, path):
        # A container that just turned healthy can still answer without the form.
        for _ in range(5):
            status, _, body = self.get(path)
            page = body.decode("utf-8", "replace")
            name = re.search(r"name='CSRFName' value='([^']+)'", page)
            token = re.search(r"name='CSRFToken' value='([^']+)'", page)
            if name and token:
                return {"CSRFName": name.group(1), "CSRFToken": token.group(1)}
            time.sleep(2)
        excerpt = re.sub(r"\s+", " ", page)[:600]
        raise AssertionError(f"no CSRF token in {path}, status {status}: {excerpt}")

    def login(self, user, secret):
        fields = self.csrf("/login.php")
        fields.update({"tl_login": user, "tl_password": secret, "reqURI": "", "destination": ""})
        _, body = self.post("/login.php?viewer=", fields)
        return "index.php?caller=login" in body


def rpc(base):
    return xmlrpc.client.ServerProxy(base + "/lib/api/xmlrpc/v1/xmlrpc.php", allow_none=True)


def is_error(answer):
    return isinstance(answer, list) and answer and isinstance(answer[0], dict) and "code" in answer[0]


def test_login():
    # Contract: LDAP login over LDAPS with a verified certificate
    print("[login]")
    report("admin logs in with a local password", Browser(BASE_URL).login("admin", ADMIN_SECRET))
    report("a wrong local password is rejected", not Browser(BASE_URL).login("admin", "wrong-" + ADMIN_SECRET))
    report("an LDAP user logs in over LDAPS", Browser(BASE_URL).login("dave", DAVE_SECRET))
    user = rpc(BASE_URL).tl.getUserByLogin({"devKey": DEVKEY, "user": "dave"})
    report("the LDAP user was created on first login",
           isinstance(user, list) and user and user[0].get("emailAddress") == "dave@example.org", repr(user)[:200])
    report("a wrong LDAP password is rejected", not Browser(BASE_URL).login("erin", DAVE_SECRET))
    report("an unknown user is rejected", not Browser(BASE_URL).login("mallory", DAVE_SECRET))
    report("an LDAP filter in the login is rejected", not Browser(BASE_URL).login("*", DAVE_SECRET))
    report("an LDAP filter injection is rejected", not Browser(BASE_URL).login("erin)(uid=*", DAVE_SECRET))
    report("an empty password is rejected", not Browser(BASE_URL).login("erin", ""))
    report("a certificate for another host is rejected", not Browser(BADTLS_URL).login("erin", ERIN_SECRET))
    report("the same login works with the right host name", Browser(BASE_URL).login("erin", ERIN_SECRET))


def test_workflow():
    # Contract: The XML-RPC API, attachments and the Excel export
    print("[XML-RPC workflow]")
    api = rpc(BASE_URL)
    key = {"devKey": DEVKEY}
    report("the dev key is valid", api.tl.checkDevKey(key) is True)
    report("a wrong dev key is rejected", is_error(api.tl.checkDevKey({"devKey": "0" * 32})))

    project = api.tl.createTestProject({**key, "testprojectname": "IT Project", "testcaseprefix": "IT",
                                        "notes": "integration test"})
    project_id = project[0]["id"]
    suite = api.tl.createTestSuite({**key, "testprojectid": project_id, "testsuitename": "Login",
                                    "details": "suite"})
    suite_id = suite[0]["id"]
    case = api.tl.createTestCase({**key, "testprojectid": project_id, "testsuiteid": suite_id,
                                  "testcasename": "Valid login", "authorlogin": "admin",
                                  "summary": "<p>A user logs in.</p>",
                                  "steps": [{"step_number": 1, "actions": "Open the page",
                                             "expected_results": "The form shows", "execution_type": 1}]})
    case_id = case[0]["id"]
    external_id = case[0]["additionalInfo"]["external_id"]
    plan = api.tl.createTestPlan({**key, "testplanname": "Release 1", "testprojectname": "IT Project"})
    plan_id = plan[0]["id"]
    added = api.tl.addTestCaseToTestPlan({**key, "testprojectid": project_id, "testplanid": plan_id,
                                          "testcaseexternalid": f"IT-{external_id}", "version": 1})
    build = api.tl.createBuild({**key, "testplanid": plan_id, "buildname": "1.0.0", "buildnotes": "first"})
    build_id = build[0]["id"]
    report("project, suite, case, plan and build are created",
           all(not is_error(x) for x in (project, suite, case, plan, added, build)))

    result = api.tl.reportTCResult({**key, "testcaseid": case_id, "testplanid": plan_id,
                                    "buildid": build_id, "status": "p", "notes": "passed in CI"})
    execution_id = result[0].get("id")
    last = api.tl.getLastExecutionResult({**key, "testplanid": plan_id, "testcaseid": case_id})
    report("a result is recorded and read back", last[0].get("status") == "p", repr(last)[:200])

    # The default allow list of TestLink holds csv, but not php or txt.
    content = b"step;result\n1;passed\n"
    upload = api.tl.uploadExecutionAttachment({**key, "executionid": execution_id, "filename": "result.csv",
                                               "filetype": "text/csv", "title": "result",
                                               "content": base64.b64encode(content).decode()})
    report("an execution attachment uploads", not is_error(upload), repr(upload)[:200])
    upload = api.tl.uploadTestCaseAttachment({**key, "testcaseid": case_id, "version": 1, "filename": "spec.csv",
                                              "filetype": "text/csv", "title": "spec",
                                              "content": base64.b64encode(content).decode()})
    report("a test case attachment uploads", not is_error(upload), repr(upload)[:200])
    upload = api.tl.uploadTestCaseAttachment({**key, "testcaseid": case_id, "version": 1, "filename": "shell.php",
                                              "filetype": "application/x-php", "title": "shell",
                                              "content": base64.b64encode(b"<?php echo 'pwned';").decode()})
    report("a PHP file is refused as attachment", is_error(upload), repr(upload)[:200])
    attachments = api.tl.getTestCaseAttachments({**key, "testcaseid": case_id})
    stored = list(attachments.values()) if isinstance(attachments, dict) else []
    report("only the allowed attachment is stored",
           len(stored) == 1 and base64.b64decode(stored[0].get("content", "")) == content, repr(attachments)[:200])

    browser = Browser(BASE_URL)
    browser.login("admin", ADMIN_SECRET)
    attachment_id = stored[0].get("id") if stored else 0
    _, headers, body = browser.get(f"/lib/attachments/attachmentdownload.php?id={attachment_id}")
    report("an attachment downloads unchanged", body == content, f"{headers.get('Content-Type')} {body[:80]!r}")

    pages = [
        "/lib/general/mainPage.php",
        "/lib/project/projectView.php",
        f"/lib/testcases/archiveData.php?edit=testcase&id={case_id}",
        "/lib/plan/planView.php",
        "/lib/usermanagement/usersView.php",
        f"/lib/results/resultsGeneral.php?format=0&tplan_id={plan_id}&tproject_id={project_id}",
        f"/lib/results/resultsTC.php?format=0&tplan_id={plan_id}&tproject_id={project_id}",
        "/lib/events/eventviewer.php",
    ]
    for page in pages:
        status, _, body = browser.get(page)
        text = body.decode("utf-8", "replace")
        match = PHP_ERROR.search(text)
        # A lost session redirects to the login form, which also renders fine.
        login_form = 'name="tl_login"' in text or "name='tl_login'" in text
        report(f"page {page.split('?')[0]} renders", status == 200 and not match and not login_form,
               f"status {status}, {match.group(0) if match else ''}{' login form' if login_form else ''}")

    status, headers, body = browser.get(
        f"/lib/results/resultsTC.php?format=3&tplan_id={plan_id}&tproject_id={project_id}")
    report("the result matrix exports to Excel",
           status == 200 and body[:4] in (b"PK\x03\x04", b"\xd0\xcf\x11\xe0") and "excel" in headers.get("Content-Type", ""),
           f"{headers.get('Content-Type')} {body[:20]!r}")
    return plan_id


def test_mail():
    # Contract: Mail over SMTP
    print("[mail]")
    browser = Browser(BASE_URL)
    fields = browser.csrf("/lostPassword.php")
    fields["login"] = "carol"
    browser.post("/lostPassword.php", fields)
    found = False
    for _ in range(20):
        with urllib.request.urlopen(MAILPIT_URL + "/api/v1/messages", timeout=10) as resp:
            messages = json.load(resp).get("messages", [])
        if any(to.get("Address") == "carol@example.org" for m in messages for to in m.get("To", [])):
            found = True
            break
        time.sleep(1)
    report("a password reset sends mail over SMTP", found)


def test_migrated():
    print("[migrated 1.9.19 database]")
    report("an MD5 password from 1.9.19 still logs in", Browser(MIGRATED_URL).login("admin", "admin"))
    api = rpc(MIGRATED_URL)
    key = {"devKey": DEVKEY}
    project = api.tl.getTestProjectByName({**key, "testprojectname": "Migrated Project"})
    report("the project from 1.9.19 is there", isinstance(project, dict) and project.get("prefix") == "MIG",
           repr(project)[:200])
    plan = api.tl.createTestPlan({**key, "testplanname": "After upgrade", "testprojectname": "Migrated Project"})
    build = api.tl.createBuild({**key, "testplanid": plan[0]["id"], "buildname": "2.0.0",
                                "commitid": "abc123", "branch": "main"})
    report("the upgraded schema accepts new builds", not is_error(plan) and not is_error(build), repr(build)[:200])


def main():
    for test in (test_login, test_workflow, test_mail, test_migrated):
        try:
            test()
        except Exception as exc:  # report and continue with the next group
            report(f"{test.__name__} completed", False, f"{type(exc).__name__}: {exc}")
    print(f"  functional: {results['pass']} passed, {results['fail']} failed")
    return 0 if results["fail"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
