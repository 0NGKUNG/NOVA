import React from "react";
import { Bell, BellRing } from "lucide-react";
import type { NovaMotionBridge } from "../../components/Nova";
import { NovaPillIndicator } from "../../components/NovaPillIndicator";
import type { PillIndicatorMode } from "../../lib/pillIndicator";

export interface PillClosedStatus {
  mode: PillIndicatorMode;
  cls: string;
  text: string;
  sub: string;
}

export interface IslandFoldedPillProps {
  pillLayerRef: React.RefObject<HTMLDivElement | null>;
  pillSizerRef: React.RefObject<HTMLDivElement | null>;
  pillMeasureRef: React.RefObject<HTMLDivElement | null>;
  closedStatusRef: React.RefObject<HTMLDivElement | null>;
  pillInnerWidthRef: React.MutableRefObject<number>;
  novaFxRef: React.MutableRefObject<NovaMotionBridge | null>;
  liveClosedStatus: PillClosedStatus;
  displayedClosedStatus: PillClosedStatus;
  showIdleNotiBadge: boolean;
  displayedShowIdleNotiBadge: boolean;
  idleNotiCountLabel: string;
  totalNotificationCount: number;
  hasUrgentNotifications: boolean;
  pillAwaitingExpand: boolean;
  pillTextAnimSeq: number;
  islandExpandedVisual: boolean;
  supernovaIntroActive: boolean;
  focusProgress: number | undefined;
  onOpenNotifications: () => void;
}

export const IslandFoldedPill: React.FC<IslandFoldedPillProps> = ({
  pillLayerRef,
  pillSizerRef,
  pillMeasureRef,
  closedStatusRef,
  pillInnerWidthRef,
  novaFxRef,
  liveClosedStatus,
  displayedClosedStatus,
  showIdleNotiBadge,
  displayedShowIdleNotiBadge,
  idleNotiCountLabel,
  totalNotificationCount,
  hasUrgentNotifications,
  pillAwaitingExpand,
  pillTextAnimSeq,
  islandExpandedVisual,
  supernovaIntroActive,
  focusProgress,
  onOpenNotifications,
}) => (
  <div ref={pillLayerRef} className="nova-pill-layer" aria-hidden={false}>
    <div ref={pillSizerRef} className="nova-pill-measure nova-pill-sizer" aria-hidden="true">
      <div className="nova-pill-orb-slot" />
      <div
        className={`nova-closed-status ${
          liveClosedStatus.mode === "idle" ? "is-idle-pill" : ""
        }${showIdleNotiBadge ? " has-idle-noti" : ""}`}
      >
        <span className={`nova-closed-label ${liveClosedStatus.cls}`}>
          <span>{liveClosedStatus.text}</span>
          {liveClosedStatus.sub && (
            <span className="nova-closed-sub">{liveClosedStatus.sub}</span>
          )}
        </span>
        {showIdleNotiBadge && (
          <span
            className={`nova-pill-noti-badge ${hasUrgentNotifications ? "is-urgent" : ""}`}
          >
            {hasUrgentNotifications ? <BellRing size={10} /> : <Bell size={10} />}
            <span>{idleNotiCountLabel}</span>
          </span>
        )}
        {liveClosedStatus.mode !== "idle" && (
          <span className="nova-pill-indicator-slot" />
        )}
      </div>
    </div>

    <div ref={pillMeasureRef} className="nova-pill-measure">
      <div className="nova-pill-orb-slot" aria-hidden="true" />
      <div
        ref={closedStatusRef}
        className={`nova-closed-status ${
          displayedClosedStatus.mode === "idle" ? "is-idle-pill" : ""
        }${displayedShowIdleNotiBadge ? " has-idle-noti" : ""}`}
      >
        <span
          key={pillTextAnimSeq}
          className={`nova-closed-label ${displayedClosedStatus.cls}${
            pillAwaitingExpand
              ? " is-awaiting-island"
              : pillTextAnimSeq > 0
                ? " nova-pill-blur-glide"
                : ""
          }`}
        >
          <span>{displayedClosedStatus.text}</span>
          {displayedClosedStatus.sub && (
            <span className="nova-closed-sub">{displayedClosedStatus.sub}</span>
          )}
        </span>
        {displayedShowIdleNotiBadge && (
          <button
            type="button"
            className={`nova-pill-noti-badge ${hasUrgentNotifications ? "is-urgent" : ""}`}
            aria-label={`Open notifications (${totalNotificationCount})`}
            onClick={(e) => {
              e.stopPropagation();
              onOpenNotifications();
            }}
          >
            {hasUrgentNotifications ? <BellRing size={10} /> : <Bell size={10} />}
            <span>{idleNotiCountLabel}</span>
          </button>
        )}
        <span
          className={`nova-pill-indicator-slot ${
            displayedClosedStatus.mode === "idle" ? "is-idle" : ""
          }`}
          aria-hidden="true"
        />
      </div>
    </div>

    <NovaPillIndicator
      mode={liveClosedStatus.mode}
      pillInnerWidthRef={pillInnerWidthRef}
      novaFxRef={novaFxRef}
      paused={islandExpandedVisual || supernovaIntroActive}
      focusProgress={focusProgress}
    />
  </div>
);
