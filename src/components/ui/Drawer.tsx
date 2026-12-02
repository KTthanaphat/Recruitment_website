"use client";

import { X } from "lucide-react";
import { useEffect, useId, useRef } from "react";
import type { KeyboardEvent, ReactNode, RefObject } from "react";
import { Button } from "@/components/ui/Button";
import { detailUtilityClassName } from "@/components/ui/detail-utility";
import { useOverlayScrollLock } from "@/components/ui/overlay-scroll-lock";

export function Drawer({
  open,
  eyebrow,
  title,
  closeLabel = "Close",
  headerActions,
  headerMeta,
  headerContent,
  mobileActionRow = false,
  uniformHeaderActions = false,
  backAction,
  variant = "side",
  inactive = false,
  children,
  onClose
}: {
  open: boolean;
  eyebrow: string;
  title: string;
  closeLabel?: string;
  headerActions?: ReactNode;
  headerMeta?: ReactNode;
  headerContent?: ReactNode;
  mobileActionRow?: boolean;
  uniformHeaderActions?: boolean;
  backAction?: ReactNode;
  variant?: "side" | "candidate-workspace";
  inactive?: boolean;
  children: ReactNode;
  onClose: () => void;
}) {
  const titleId = useId();
  const panelRef = useRef<HTMLElement>(null);

  useDrawerFocus(open && !inactive, panelRef, onClose);
  useOverlayScrollLock(open);

  useEffect(() => {
    const panel = panelRef.current;
    if (!panel) return;
    if (inactive) panel.setAttribute("inert", "");
    else panel.removeAttribute("inert");
  }, [inactive, open]);

  if (!open) return null;

  return (
    <div className="fixed inset-0 z-[55] flex justify-end bg-navy/45">
      <aside
        ref={panelRef}
        role="dialog"
        aria-modal={inactive ? undefined : "true"}
        aria-hidden={inactive || undefined}
        aria-labelledby={titleId}
        tabIndex={-1}
        onKeyDown={(event) => trapDrawerTabKey(event, panelRef.current)}
        className={`h-full min-w-0 w-full overflow-x-hidden overflow-y-auto overscroll-contain bg-white shadow-2xl outline-none ${variant === "candidate-workspace" ? "sm:max-w-2xl sm:border-l sm:border-[#D7DEE8]" : "sm:max-w-2xl"}`}
      >
        <div className={`sticky top-0 z-30 grid min-w-0 grid-cols-[minmax(0,1fr)_auto] items-start ${mobileActionRow ? "sm:grid-cols-[minmax(0,1fr)_auto_auto]" : ""} gap-3 border-b border-[#D7DEE8] bg-white px-4 py-4 sm:px-5`}>
          <div className="min-w-0">
            {headerContent ? <><h3 id={titleId} className="sr-only">{title}</h3>{headerContent}</> : <>
              {backAction ? <div className="mb-2">{backAction}</div> : null}
              <p className="mb-1 text-xs font-medium uppercase tracking-normal text-slate">{eyebrow}</p>
              <h3 id={titleId} className="break-words text-xl font-semibold text-navy">{title}</h3>
              {headerMeta ? <div className="mt-2 flex min-w-0 flex-wrap items-center gap-2">{headerMeta}</div> : null}
            </>}
          </div>
          {mobileActionRow && headerActions ? <div className={`col-span-2 row-start-2 flex ${uniformHeaderActions ? "items-center" : "items-start"} justify-end sm:col-span-1 sm:col-start-2 sm:row-start-1`}>{headerActions}</div> : null}
          <div className={`flex ${uniformHeaderActions ? "items-center" : "items-start"} justify-end gap-2 ${mobileActionRow ? "col-start-2 row-start-1 sm:col-start-3" : ""}`}>
            {!mobileActionRow ? headerActions : null}
            <Button
              type="button"
              variant="ghost"
              size="icon-sm"
              onClick={onClose}
              title={closeLabel}
              aria-label={closeLabel}
              data-detail-utility={uniformHeaderActions || undefined}
              className={uniformHeaderActions ? detailUtilityClassName() : "relative text-slate after:absolute after:-inset-1 hover:text-navy"}
              icon={<X size={uniformHeaderActions ? 18 : 16} aria-hidden="true" />}
            />
          </div>
        </div>
        <div className="min-w-0 p-4 sm:p-5">{children}</div>
      </aside>
    </div>
  );
}

function useDrawerFocus(open: boolean, panelRef: RefObject<HTMLElement>, onClose: () => void) {
  const onCloseRef = useRef(onClose);
  onCloseRef.current = onClose;
  useEffect(() => {
    if (!open) return;
    const previousFocus = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const focusTimer = window.setTimeout(() => panelRef.current?.focus(), 0);

    function onKeyDown(event: globalThis.KeyboardEvent) {
      if (event.key !== "Escape" || event.defaultPrevented) return;
      const dialogs = document.querySelectorAll('[role="dialog"][aria-modal="true"]');
      if (dialogs[dialogs.length - 1] !== panelRef.current) return;
      event.preventDefault();
      onCloseRef.current();
    }

    document.addEventListener("keydown", onKeyDown);
    return () => {
      window.clearTimeout(focusTimer);
      document.removeEventListener("keydown", onKeyDown);
      previousFocus?.focus();
    };
  }, [open, panelRef]);
}

function trapDrawerTabKey(event: KeyboardEvent, container: HTMLElement | null) {
  if (event.key !== "Tab" || !container) return;
  const focusable = Array.from(
    container.querySelectorAll<HTMLElement>(
      'a[href], button:not([disabled]), textarea:not([disabled]), input:not([disabled]), select:not([disabled]), details summary, [tabindex]:not([tabindex="-1"])'
    )
  ).filter((element) => !element.hasAttribute("disabled") && !element.getAttribute("aria-hidden"));
  if (focusable.length === 0) {
    event.preventDefault();
    container.focus();
    return;
  }
  const first = focusable[0];
  const last = focusable[focusable.length - 1];
  if (event.shiftKey && document.activeElement === first) {
    event.preventDefault();
    last.focus();
  } else if (!event.shiftKey && document.activeElement === last) {
    event.preventDefault();
    first.focus();
  }
}
