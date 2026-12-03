const { execFileSync } = require('child_process');

const run = process.env.INPUT_RUN;
const shell = process.env.INPUT_SHELL || 'bash';
if (!run) {
  throw new Error("The 'run' input is required");
}

const shellName = shell.replaceAll('\\', '/').split('/').at(-1).toLowerCase();
const shellArgs = ['powershell.exe', 'powershell', 'pwsh.exe', 'pwsh'].includes(shellName)
  ? ['-Command', run]
  : shellName === 'cmd.exe'
    ? ['/D', '/S', '/C', run]
    : ['-c', run];

execFileSync(shell, shellArgs, { stdio: 'inherit' });
