const test = require("node:test");
const assert = require("node:assert/strict");

const { _testHelpers } = require("../index");

test("escapeHtml escapes HTML special characters", () => {
  assert.equal(
    _testHelpers.escapeHtml(`<script>"Alice" & 'Bob'</script>`),
    "&lt;script&gt;&quot;Alice&quot; &amp; &#39;Bob&#39;&lt;/script&gt;"
  );
});

test("buildVerificationEmailContent builds personalized multipart email", () => {
  const result = _testHelpers.buildVerificationEmailContent({
    displayName: "Maya <3",
    verificationLink: "https://soulmate.example/verify?oobCode=123&mode=verifyEmail",
  });

  assert.equal(result.subject, "Verify your email for Soulmate");
  assert.match(result.text, /^Hi Maya <3,/);
  assert.match(result.text, /https:\/\/soulmate\.example\/verify\?oobCode=123&mode=verifyEmail/);
  assert.match(result.html, /Hi Maya &lt;3,/);
  assert.match(result.html, /Verify Email Address/);
  assert.match(
    result.html,
    /https:\/\/soulmate\.example\/verify\?oobCode=123&amp;mode=verifyEmail/
  );
});

test("resolveContinueUrl defaults to https://soulmateapp.link", () => {
  assert.equal(_testHelpers.resolveContinueUrl(""), "https://soulmateapp.link");
  assert.equal(_testHelpers.resolveContinueUrl(undefined), "https://soulmateapp.link");
  assert.equal(
    _testHelpers.resolveContinueUrl(" https://custom.example/done "),
    "https://custom.example/done"
  );
});

test("buildVerificationEmailContent falls back to generic greeting when name is empty", () => {
  const result = _testHelpers.buildVerificationEmailContent({
    displayName: "   ",
    verificationLink: "https://soulmate.example/verify",
  });

  assert.match(result.text, /^Hi there,/);
  assert.match(result.html, /Hi there,/);
});

test("buildPasswordResetEmailContent builds reset email", () => {
  const result = _testHelpers.buildPasswordResetEmailContent({
    resetLink: "https://soulmate.example/reset?a=1&b=2",
  });

  assert.equal(result.subject, "Reset your Soulmate password");
  assert.match(result.text, /https:\/\/soulmate\.example\/reset/);
  assert.match(result.html, /Reset Password/);
  assert.match(result.html, /a=1&amp;b=2/);
});

test("isTransientResendFailure only retries transient failures", () => {
  assert.equal(_testHelpers.isTransientResendFailure({ statusCode: 429 }), true);
  assert.equal(_testHelpers.isTransientResendFailure({ statusCode: 500 }), true);
  assert.equal(_testHelpers.isTransientResendFailure({ statusCode: 503 }), true);
  assert.equal(_testHelpers.isTransientResendFailure({ statusCode: 400 }), false);
  assert.equal(_testHelpers.isTransientResendFailure({ statusCode: 422 }), false);
});

test("getResendRetryDelayMs honors retry-after and has bounded backoff", () => {
  assert.equal(
    _testHelpers.getResendRetryDelayMs({ headers: { "retry-after": "3" } }, 1),
    3000
  );
  assert.equal(_testHelpers.getResendRetryDelayMs({}, 1), 250);
  assert.equal(_testHelpers.getResendRetryDelayMs({}, 4), 2000);
});

test("sendResendEmailWithRetry retries 429 and returns email id", async () => {
  let attempts = 0;
  let requestOptions;
  const resendClient = {
    emails: {
      send: async (payload, options) => {
        attempts++;
        requestOptions = options;
        if (attempts === 1) {
          return { data: null, error: { statusCode: 429, code: "rate_limit_exceeded" } };
        }
        return { data: { id: "email_test_123" }, error: null };
      },
    },
  };

  const result = await _testHelpers.sendResendEmailWithRetry({
    apiKey: "test_key",
    payload: { from: "Soulmate <noreply@mail.soulmateapp.link>", to: ["test@example.com"] },
    idempotencyKey: "verification-test-key",
    resendClient,
    sleep: async () => {},
  });

  assert.equal(attempts, 2);
  assert.equal(requestOptions.idempotencyKey, "verification-test-key");
  assert.equal(result.error, null);
  assert.equal(result.data.id, "email_test_123");
});

test("sendResendEmailWithRetry does not retry 400 errors", async () => {
  let attempts = 0;
  const resendClient = {
    emails: {
      send: async () => {
        attempts++;
        return { data: null, error: { statusCode: 400, code: "validation_error" } };
      },
    },
  };

  const result = await _testHelpers.sendResendEmailWithRetry({
    apiKey: "test_key",
    payload: { from: "Soulmate <noreply@mail.soulmateapp.link>", to: ["test@example.com"] },
    idempotencyKey: "bad-request-test-key",
    resendClient,
  });

  assert.equal(attempts, 1);
  assert.equal(result.error.statusCode, 400);
});

test("generateActionLinkWithFallback retries without settings on unauthorized-continue-uri", async () => {
  const calls = [];
  const link = await _testHelpers.generateActionLinkWithFallback({
    generator: async (email, settings) => {
      calls.push({ email, settings });
      if (settings) {
        const err = new Error("Continue URL not whitelisted");
        err.code = "auth/unauthorized-continue-uri";
        throw err;
      }
      return "https://default.firebaseapp.com/__/auth/action?oobCode=abc";
    },
    email: "maya@example.com",
    continueUrl: "https://soulmateapp.link",
    linkType: "verification",
  });

  assert.equal(calls.length, 2);
  assert.deepEqual(calls[0].settings, {
    url: "https://soulmateapp.link",
    handleCodeInApp: false,
  });
  assert.equal(calls[1].settings, undefined);
  assert.equal(link, "https://default.firebaseapp.com/__/auth/action?oobCode=abc");
});
