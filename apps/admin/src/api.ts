import { useCallback, useEffect, useState } from 'react';
import type {
  Session,
  SupportDialogDetail,
  SupportDialogPage,
  SupportMessage,
  SupportSummary,
} from './types';

export class ApiError extends Error {
  constructor(
    public readonly status: number,
    message: string,
  ) {
    super(message);
    this.name = 'ApiError';
  }
}

export class UnauthorizedError extends ApiError {
  constructor() {
    super(401, 'нужен вход');
    this.name = 'UnauthorizedError';
  }
}

let unauthorizedHandler: (() => void) | null = null;

export function setUnauthorizedHandler(handler: (() => void) | null): void {
  unauthorizedHandler = handler;
}

async function request<T>(path: string, init: RequestInit = {}): Promise<T> {
  const headers = new Headers(init.headers);
  headers.set('X-Requested-With', 'BackpeerAdmin');
  if (init.body !== undefined && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json');
  }
  const response = await fetch(path, {
    ...init,
    credentials: 'same-origin',
    headers,
  });
  const text = await response.text();
  let body: unknown = null;
  if (text) {
    try {
      body = JSON.parse(text) as unknown;
    } catch {
      body = null;
    }
  }
  if (response.status === 401) {
    unauthorizedHandler?.();
    throw new UnauthorizedError();
  }
  if (!response.ok) {
    const message =
      body !== null &&
      typeof body === 'object' &&
      'error' in body &&
      typeof (body as { error: unknown }).error === 'string'
        ? (body as { error: string }).error
        : `HTTP ${response.status}`;
    throw new ApiError(response.status, message);
  }
  return body as T;
}

export async function login(
  user: string,
  password: string,
): Promise<Session> {
  return request<Session>('/api/login', {
    method: 'POST',
    body: JSON.stringify({ user, password }),
  });
}

export async function logout(): Promise<void> {
  await request<{ ok: boolean }>('/api/logout', { method: 'POST' });
}

export async function currentSession(): Promise<Session | null> {
  const controller = new AbortController();
  const timer = window.setTimeout(() => controller.abort(), 10_000);
  try {
    const response = await fetch('/api/session', {
      credentials: 'same-origin',
      headers: { 'X-Requested-With': 'BackpeerAdmin' },
      signal: controller.signal,
    });
    if (response.status === 401) return null;
    if (!response.ok) {
      throw new ApiError(response.status, `HTTP ${response.status}`);
    }
    return (await response.json()) as Session;
  } finally {
    window.clearTimeout(timer);
  }
}

export interface FetchState<T> {
  data: T | null;
  loading: boolean;
  error: string | null;
  reload: () => void;
}

/** Загружает JSON по адресу; `null` — ничего не загружать. */
export function useFetch<T>(path: string | null): FetchState<T> {
  const [data, setData] = useState<T | null>(null);
  const [loading, setLoading] = useState(path !== null);
  const [error, setError] = useState<string | null>(null);
  const [version, setVersion] = useState(0);

  useEffect(() => {
    if (path === null) {
      setLoading(false);
      return;
    }
    const controller = new AbortController();
    setLoading(true);
    setError(null);
    fetch(path, {
      credentials: 'same-origin',
      headers: { 'X-Requested-With': 'BackpeerAdmin' },
      signal: controller.signal,
    })
      .then(async (response) => {
        if (response.status === 401) {
          unauthorizedHandler?.();
          throw new UnauthorizedError();
        }
        const text = await response.text();
        let body: unknown = null;
        if (text) {
          try {
            body = JSON.parse(text) as unknown;
          } catch {
            throw new ApiError(response.status, 'ответ сервера не JSON');
          }
        }
        if (!response.ok) {
          const message =
            body !== null &&
            typeof body === 'object' &&
            'error' in body &&
            typeof (body as { error: unknown }).error === 'string'
              ? (body as { error: string }).error
              : `HTTP ${response.status}`;
          throw new ApiError(response.status, message);
        }
        return body as T;
      })
      .then((body) => {
        if (!controller.signal.aborted) setData(body);
      })
      .catch((cause: unknown) => {
        if (controller.signal.aborted) return;
        if (cause instanceof DOMException && cause.name === 'AbortError') return;
        setError(cause instanceof Error ? cause.message : 'ошибка загрузки');
      })
      .finally(() => {
        if (!controller.signal.aborted) setLoading(false);
      });
    return () => controller.abort();
  }, [path, version]);

  const reload = useCallback(() => setVersion((v) => v + 1), []);
  return { data, loading, error, reload };
}

export function download(path: string): void {
  window.location.assign(path);
}

export async function supportDialogs(
  status: string,
  query: string,
  page: number,
  limit = 50,
): Promise<SupportDialogPage> {
  const params = new URLSearchParams({
    status,
    query,
    limit: String(limit),
    offset: String((page - 1) * limit),
  });
  return request<SupportDialogPage>(`/api/support/dialogs?${params}`);
}

export async function supportDialog(
  id: number,
): Promise<SupportDialogDetail> {
  return request<SupportDialogDetail>(`/api/support/dialogs/${id}`);
}

export async function supportMarkRead(id: number): Promise<{ unread: number }> {
  return request<{ unread: number }>(`/api/support/dialogs/${id}/read`, {
    method: 'POST',
  });
}

export async function supportReply(
  id: number,
  text: string,
): Promise<{ message: SupportMessage }> {
  return request<{ message: SupportMessage }>(
    `/api/support/dialogs/${id}/reply`,
    {
      method: 'POST',
      body: JSON.stringify({ text }),
    },
  );
}

export async function supportSetStatus(
  id: number,
  status: 'open' | 'closed',
): Promise<{ dialog: SupportDialogDetail }> {
  return request<{ dialog: SupportDialogDetail }>(
    `/api/support/dialogs/${id}/status`,
    {
      method: 'POST',
      body: JSON.stringify({ status }),
    },
  );
}

/** Число непрочитанных сообщений для значка в меню. */
export function useSupportUnread(intervalMs = 30_000): number {
  const [unread, setUnread] = useState(0);
  useEffect(() => {
    let alive = true;
    let timer: number | null = null;
    const load = async () => {
      try {
        const response = await fetch('/api/support/summary', {
          credentials: 'same-origin',
          headers: { 'X-Requested-With': 'BackpeerAdmin' },
        });
        if (response.status === 401) {
          unauthorizedHandler?.();
          if (alive) setUnread(0);
          return;
        }
        if (!response.ok) {
          if (alive) setUnread(0);
          return;
        }
        const summary = (await response.json()) as SupportSummary;
        if (alive) setUnread(summary.unreadMessages ?? 0);
      } catch {
        if (alive) setUnread(0);
      }
    };
    void load();
    timer = window.setInterval(load, intervalMs);
    return () => {
      alive = false;
      if (timer !== null) window.clearInterval(timer);
    };
  }, [intervalMs]);
  return unread;
}
