import { useEffect, useRef, useState } from 'react';
import {
  supportMarkRead,
  supportReply,
  supportSetStatus,
  useFetch,
} from '../api';
import { Icon } from '../components/Icon';
import {
  Badge,
  Card,
  Empty,
  ErrorBox,
  Loading,
  SearchField,
  Tabs,
} from '../components/ui';
import { formatAgo, formatDateTime, formatNumber } from '../lib/format';
import { Link, navigate, useTitle } from '../lib/router';
import { useDebounced } from '../lib/useDebounced';
import type { SupportDialogDetail, SupportDialogPage } from '../types';

/** Поддержка: обращения из Telegram и ответы оператора. */
export function Support({ dialogId }: { dialogId: number | null }) {
  useTitle('Поддержка');
  const [status, setStatus] = useState('open');
  const [query, setQuery] = useState('');
  const [page, setPage] = useState(1);
  const [reply, setReply] = useState('');
  const [sending, setSending] = useState(false);
  const [actionError, setActionError] = useState<string | null>(null);
  const debounced = useDebounced(query);
  const limit = 50;
  const messagesRef = useRef<HTMLDivElement>(null);
  const lastDialogRef = useRef<number | null>(null);

  useEffect(() => setPage(1), [debounced, status]);

  const listPath = `/api/support/dialogs?${new URLSearchParams({
    status,
    query: debounced,
    limit: String(limit),
    offset: String((page - 1) * limit),
  })}`;
  const list = useFetch<SupportDialogPage>(listPath);
  const detail = useFetch<SupportDialogDetail>(
    dialogId === null ? null : `/api/support/dialogs/${dialogId}`,
  );

  // Список обновляется сам: оператор видит новое обращение без перезагрузки.
  useEffect(() => {
    const timer = window.setInterval(list.reload, 12_000);
    return () => window.clearInterval(timer);
  }, [list.reload]);

  useEffect(() => {
    const timer = window.setInterval(detail.reload, 10_000);
    return () => window.clearInterval(timer);
  }, [detail.reload]);

  // Открытый диалог считается прочитанным, когда оператор его видит.
  useEffect(() => {
    if (dialogId === null || detail.data === null) return;
    if (detail.data.unread === 0) return;
    void supportMarkRead(dialogId)
      .then(() => {
        detail.reload();
        list.reload();
      })
      .catch(() => undefined);
  }, [dialogId, detail.data?.id, detail.data?.unread, detail.reload, list.reload]);

  useEffect(() => {
    setReply('');
    setActionError(null);
  }, [dialogId]);

  const messages = detail.data?.messages ?? [];
  useEffect(() => {
    const element = messagesRef.current;
    if (!element) return;
    const changed = lastDialogRef.current !== dialogId;
    lastDialogRef.current = dialogId;
    const nearBottom =
      element.scrollHeight - element.scrollTop - element.clientHeight < 160;
    if (changed || nearBottom) element.scrollTop = element.scrollHeight;
  }, [dialogId, messages.length]);

  const send = async () => {
    if (dialogId === null || sending) return;
    const text = reply.trim();
    if (text.length === 0) return;
    setSending(true);
    setActionError(null);
    try {
      await supportReply(dialogId, text);
      setReply('');
      detail.reload();
      list.reload();
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'не удалось отправить');
    } finally {
      setSending(false);
    }
  };

  const toggleStatus = async () => {
    if (dialogId === null || detail.data === null) return;
    setActionError(null);
    try {
      await supportSetStatus(
        dialogId,
        detail.data.status === 'open' ? 'closed' : 'open',
      );
      detail.reload();
      list.reload();
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'не удалось изменить');
    }
  };

  const summary = list.data?.summary;
  const lastPollAt = summary?.bot?.lastPollAt;
  const botDown =
    summary?.bot?.lastError != null ||
    (lastPollAt != null && Date.now() - Date.parse(lastPollAt) > 120_000);

  return (
    <div className="page">
      <header className="page-head">
        <div>
          <h1>Поддержка</h1>
          <p className="muted">
            Обращения клиентов из Telegram. Ответ уходит в чат и сохраняется в
            истории; база координатора по-прежнему только читается.
          </p>
        </div>
        <div className="head-actions">
          {summary?.bot?.username && (
            <Badge tone={botDown ? 'warn' : 'good'}>
              @{summary.bot?.username}
            </Badge>
          )}
          <button
            type="button"
            className="button"
            onClick={() => {
              list.reload();
              detail.reload();
            }}
          >
            <Icon name="refresh" size={16} /> Обновить
          </button>
        </div>
      </header>

      {botDown && (
        <div className="notice notice-warn" role="status">
          <Icon name="alert" />
          <div>
            <strong>Бот не на связи</strong>
            <p>
              {summary?.bot?.lastError ??
                'Последний опрос Telegram был давно. Новые сообщения могут не приходить.'}
            </p>
          </div>
        </div>
      )}

      {summary && (
        <div className="stat-grid">
          <div className="stat">
            <span className="stat-label">Открытых обращений</span>
            <strong className="stat-value">
              {formatNumber(summary.openDialogs)}
            </strong>
            <span className="stat-hint">
              {formatNumber(summary.unreadDialogs)} с новыми сообщениями
            </span>
          </div>
          <div className="stat">
            <span className="stat-label">Непрочитанных</span>
            <strong className="stat-value">
              {formatNumber(summary.unreadMessages)}
            </strong>
            <span className="stat-hint">ждут ответа оператора</span>
          </div>
          <div className="stat">
            <span className="stat-label">За 24 часа</span>
            <strong className="stat-value">
              {formatNumber(summary.inbound24h)}
            </strong>
            <span className="stat-hint">
              входящих, {formatNumber(summary.outbound24h)} ответов
            </span>
          </div>
          <div className="stat">
            <span className="stat-label">Закрыто за сутки</span>
            <strong className="stat-value">
              {formatNumber(summary.closed24h)}
            </strong>
            <span className="stat-hint">
              {summary.oldestWaitingAt
                ? `Старейшее ждёт с ${formatDateTime(summary.oldestWaitingAt)}`
                : 'Очередь пуста'}
            </span>
          </div>
        </div>
      )}

      <div
        className={`support-layout ${dialogId === null ? '' : 'thread-open'}`}
      >
        <Card className="support-list-card">
          <div className="support-list-head">
            <Tabs
              value={status}
              onChange={setStatus}
              options={[
                {
                  value: 'open',
                  label: 'Открытые',
                  count: summary?.openDialogs,
                },
                { value: 'closed', label: 'Закрытые' },
                { value: 'all', label: 'Все' },
              ]}
            />
            <SearchField
              value={query}
              onChange={setQuery}
              placeholder="Имя, @username или текст"
            />
          </div>
          {list.loading && list.data === null && <Loading />}
          {list.error && (
            <ErrorBox message={list.error} onRetry={list.reload} />
          )}
          {list.data && list.data.items.length === 0 && (
            <Empty title="Обращений нет">
              Клиенты напишут боту — обращения появятся здесь.
            </Empty>
          )}
          {list.data && list.data.items.length > 0 && (
            <div className="support-list">
              {list.data.items.map((dialog) => (
                <button
                  type="button"
                  key={dialog.id}
                  className={
                    dialog.id === dialogId
                      ? 'support-item active'
                      : 'support-item'
                  }
                  onClick={() => navigate(`/support/${dialog.id}`)}
                >
                  <span className="support-avatar" aria-hidden="true">
                    {initials(dialog.user.name)}
                  </span>
                  <span className="support-item-body">
                    <span className="support-item-top">
                      <strong className="ellipsis">{dialog.user.name}</strong>
                      <span className="muted small-text">
                        {formatAgo(dialog.lastMessageAt)}
                      </span>
                    </span>
                    <span className="support-item-bottom">
                      <span className="ellipsis muted">
                        {dialog.lastMessage
                          ? `${
                              dialog.lastMessage.direction === 'out'
                                ? 'Вы: '
                                : ''
                            }${dialog.lastMessage.text}`
                          : 'Сообщений нет'}
                      </span>
                      {dialog.unread > 0 && dialog.status === 'open' && (
                        <span className="support-unread">
                          {dialog.unread}
                        </span>
                      )}
                    </span>
                  </span>
                </button>
              ))}
            </div>
          )}
          {list.data && list.data.total > limit && (
            <div className="support-pager">
              <button
                type="button"
                className="button small"
                disabled={page <= 1}
                onClick={() => setPage(page - 1)}
              >
                Назад
              </button>
              <span className="muted small-text">
                {page} из {Math.ceil(list.data.total / limit)}
              </span>
              <button
                type="button"
                className="button small"
                disabled={page * limit >= list.data.total}
                onClick={() => setPage(page + 1)}
              >
                Вперёд
              </button>
            </div>
          )}
        </Card>

        <Card className="support-thread-card">
          {dialogId === null && (
            <div className="support-placeholder">
              <Icon name="chat" size={34} />
              <strong>Выберите обращение</strong>
              <p className="muted">
                Слева — переписка клиентов с ботом. Ответьте здесь — клиент
                увидит ответ в Telegram.
              </p>
            </div>
          )}
          {dialogId !== null && detail.loading && detail.data === null && (
            <Loading />
          )}
          {dialogId !== null && detail.error && (
            <ErrorBox message={detail.error} onRetry={detail.reload} />
          )}
          {dialogId !== null && detail.data && (
            <>
              <header className="support-thread-head">
                <div className="support-thread-who">
                  <Link to="/support" className="support-back">
                    <Icon name="back" size={15} /> К списку
                  </Link>
                  <div>
                    <h2>{detail.data.user.name}</h2>
                    <p className="muted small-text">
                      {detail.data.user.username
                        ? `@${detail.data.user.username} · `
                        : ''}
                      Telegram ID {detail.data.user.userId} · обращение №
                      {detail.data.id} от{' '}
                      {formatDateTime(detail.data.createdAt)}
                    </p>
                  </div>
                </div>
                <div className="head-actions">
                  <Badge tone={detail.data.status === 'open' ? 'good' : 'neutral'}>
                    {detail.data.status === 'open' ? 'открыто' : 'закрыто'}
                  </Badge>
                  <button
                    type="button"
                    className="button small"
                    onClick={toggleStatus}
                  >
                    <Icon
                      name={detail.data.status === 'open' ? 'check' : 'refresh'}
                      size={14}
                    />
                    {detail.data.status === 'open' ? 'Закрыть' : 'Открыть'}
                  </button>
                </div>
              </header>

              <div className="support-messages" ref={messagesRef}>
                {messages.length === 0 && (
                  <Empty title="Сообщений пока нет" />
                )}
                {messages.map((message) => (
                  <div
                    key={message.id}
                    className={
                      message.direction === 'out'
                        ? 'support-message out'
                        : 'support-message in'
                    }
                  >
                    <div className="support-message-text">{message.text}</div>
                    <div className="support-message-meta">
                      {message.direction === 'out'
                        ? `Ответил ${message.operator ?? 'оператор'}`
                        : 'Клиент'}{' '}
                      · {formatDateTime(message.at)}
                    </div>
                  </div>
                ))}
              </div>

              {actionError && (
                <div className="notice notice-bad support-action-error">
                  <Icon name="alert" />
                  <p>{actionError}</p>
                </div>
              )}

              {detail.data.status === 'open' ? (
                <div className="support-compose">
                  <textarea
                    value={reply}
                    maxLength={4000}
                    aria-label="Ответ клиенту"
                    placeholder="Ответ клиенту…"
                    onChange={(event) => setReply(event.target.value)}
                    onKeyDown={(event) => {
                      if ((event.ctrlKey || event.metaKey) && event.key === 'Enter') {
                        event.preventDefault();
                        void send();
                      }
                    }}
                  />
                  <div className="support-compose-foot">
                    <span className="muted small-text">
                      {reply.length} / 4000 · Ctrl+Enter — отправить
                    </span>
                    <button
                      type="button"
                      className="button primary"
                      disabled={sending || reply.trim().length === 0}
                      onClick={() => void send()}
                    >
                      <Icon name="send" size={15} />
                      {sending ? 'Отправка…' : 'Отправить'}
                    </button>
                  </div>
                </div>
              ) : (
                <div className="support-closed">
                  <span className="muted">
                    Обращение закрыто
                    {detail.data.closedBy
                      ? ` (${detail.data.closedBy})`
                      : ''}
                    . Чтобы ответить, откройте его снова.
                  </span>
                  <button
                    type="button"
                    className="button small"
                    onClick={toggleStatus}
                  >
                    Открыть обращение
                  </button>
                </div>
              )}
            </>
          )}
        </Card>
      </div>
    </div>
  );
}

function initials(name: string): string {
  const parts = name.split(/\s+/).filter(Boolean);
  return parts
    .slice(0, 2)
    .map((part) => part[0]?.toUpperCase() ?? '')
    .join('');
}
