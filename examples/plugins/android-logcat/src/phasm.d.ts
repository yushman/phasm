export interface PhasmThemeColors {
  bg: string;
  surface: string;
  surfaceElevated: string;
  text: string;
  textSecondary: string;
  border: string;
  accent: string;
  danger: string;
  warning: string;
  success: string;
}

export interface PhasmTheme {
  appearance: "dark" | "light";
  colors: PhasmThemeColors;
}

export interface PhasmContext {
  workspaceRoot: string | null;
  pluginDir: string;
  pluginId: string;
  viewId: string;
  theme: PhasmTheme;
}

export interface PhasmProcessOptions {
  cwd?: string;
  env?: Record<string, string>;
}

export interface PhasmExecResult {
  exitCode: number;
  stdout: string;
  stderr: string;
}

export interface PhasmSpawnResult {
  pid: string;
}

export type PhasmProcessStream = "stdout" | "stderr";

export interface PhasmProcessOutputEvent {
  stream: PhasmProcessStream;
  data: string;
}

export interface PhasmProcessExitEvent {
  exitCode: number;
}

export type PhasmUnsubscribe = () => void;

export interface PhasmBridge {
  getContext(): Promise<PhasmContext>;
  openFile(path: string, line?: number, column?: number): Promise<null>;
  pasteToTerminal(text: string, sendEnter?: boolean): Promise<boolean>;
  exec(
    command: string,
    args?: string[],
    options?: PhasmProcessOptions
  ): Promise<PhasmExecResult>;
  spawn(
    command: string,
    args?: string[],
    options?: PhasmProcessOptions
  ): Promise<PhasmSpawnResult>;
  kill(pid: string): Promise<null>;
  onProcessOutput(
    pid: string,
    cb: (event: PhasmProcessOutputEvent) => void
  ): PhasmUnsubscribe;
  onProcessExit(
    pid: string,
    cb: (event: PhasmProcessExitEvent) => void
  ): PhasmUnsubscribe;
  onThemeChange(cb: (theme: PhasmTheme) => void): PhasmUnsubscribe;
  onContextChange(cb: (ctx: PhasmContext) => void): PhasmUnsubscribe;
}

declare global {
  interface Window {
    phasm: PhasmBridge;
  }
}
