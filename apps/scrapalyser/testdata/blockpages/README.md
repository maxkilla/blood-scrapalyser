# Block page fixtures

Each `NAME.http` is a response as a server sent it: the status line, the headers, an empty line
and the body. `NAME.expect` says what scrapalyser must report for it:

```
antibot=DataDome
reason=captcha
```

`integration.sh` serves every fixture from the local test site at `/fixture/NAME` and checks both.

The pages here now are reconstructed from each vendor's known markers, not captured: a captured
page catches drift that a reconstruction can't. To replace one with a real capture, run this from
the repository root on a machine where the site blocks you:

```sh
sh apps/scrapalyser/testdata/capture-block-page.sh https://blocked.example/ datadome-captcha "DataDome" captcha
```

Check the `.http` file for anything of yours, such as your IP address or a session cookie, before
you commit it.
