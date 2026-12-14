/*
# Copyright 2026 OpenC3, Inc.
# All Rights Reserved.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
# See LICENSE.md for more details.
#
# This file may also be used under the terms of a commercial license
# if purchased from OpenC3, Inc.
*/

import React from "react";
import clsx from "clsx";
import styles from "./styles.module.css";

// Each check a command passes through, in the order the code runs them.
// layer: the tab (0-4) that introduces the check. kind: pass | prompt | held | block | skip.
const CHECKS = [
  {
    id: "authn",
    layer: 0,
    name: "Authentication",
    where: "Every API request",
    manual: {
      kind: "block",
      text: (
        <>
          The browser session token must be valid. Core uses the COSMOS
          password; Enterprise uses your Keycloak login.
        </>
      ),
    },
    script: {
      kind: "block",
      text: (
        <>
          The script runs as the user who started it and sends that user's token
          with every command.
        </>
      ),
    },
  },
  {
    id: "rbac",
    layer: 2,
    enterprise: true,
    name: "Roles & permissions",
    where: "RBAC",
    core: "Core has no roles. Anyone who can log in can send any command and run any script.",
    manual: {
      kind: "block",
      text: (
        <>
          Your role must grant <code>cmd</code> for this target and packet. The
          built-in operator and runner roles do; viewer, admin, and approver
          don't. Custom roles can grant it for specific targets or packets.
        </>
      ),
    },
    script: {
      kind: "block",
      text: (
        <>
          Starting the script needs <code>script_run</code>. After that, every{" "}
          <code>cmd()</code> is checked for <code>cmd</code>, as the user who
          started the script.
        </>
      ),
    },
  },
  {
    id: "authority",
    layer: 3,
    enterprise: true,
    name: "Command Authority",
    where: "Scope setting",
    core: "Core has no Command Authority. Several users can command the same target at the same time.",
    manual: {
      kind: "block",
      text: (
        <>
          You must hold Command Authority for the target, or the command is
          rejected.
        </>
      ),
    },
    script: {
      kind: "skip",
      text: (
        <>
          Commands from a running script aren't checked. Starting the script,
          and controls like Go, Pause, or answering a prompt, need authority for
          the target folder the script is in. Calendar and Autonomic aren't
          affected.
        </>
      ),
    },
  },
  {
    id: "disabled",
    layer: 0,
    name: "Disabled commands",
    where: "DISABLED keyword",
    manual: {
      kind: "block",
      text: (
        <>
          <code>DISABLED</code> commands are hidden in Command Sender and
          rejected if sent.
        </>
      ),
    },
    script: {
      kind: "block",
      text: (
        <>
          <code>cmd()</code> raises a <code>DisabledError</code>. Admins can
          turn sending on or off at runtime with <code>enable_cmd</code> and{" "}
          <code>disable_cmd</code>.
        </>
      ),
    },
  },
  {
    id: "range",
    layer: 0,
    name: "Build & range check",
    where: "Interface microservice",
    manual: {
      kind: "block",
      text: (
        <>
          Out of range values are rejected, unless you turn off range checking
          in Command Sender.
        </>
      ),
    },
    script: {
      kind: "block",
      text: (
        <>
          Out of range values raise an error, unless you use{" "}
          <code>cmd_no_range_check</code> or <code>cmd_no_checks</code>.
        </>
      ),
    },
  },
  {
    id: "hazardous",
    layer: 1,
    name: "Hazardous check",
    where: "HAZARDOUS keyword or state",
    manual: {
      kind: "prompt",
      text: (
        <>
          Opens an "Are you sure?" dialog. Command Sender also asks when you
          ignore range checks or disable parameter conversions. Cancel and
          nothing is sent.
        </>
      ),
    },
    script: {
      kind: "prompt",
      text: (
        <>
          <code>cmd()</code> pauses the script with a prompt, then resends once
          you confirm. <code>cmd_no_hazardous_check</code> and{" "}
          <code>cmd_no_checks</code> skip the prompt.
        </>
      ),
    },
  },
  {
    id: "critical",
    layer: 4,
    enterprise: true,
    name: "Critical Commanding",
    where: "Scope setting: OFF, NORMAL, ALL",
    core: "Core has no approval step. HAZARDOUS commands get only the confirmation prompt, and RESTRICTED commands are sent like any other command.",
    manual: {
      kind: "held",
      text: (
        <>
          NORMAL holds <code>HAZARDOUS</code> and <code>RESTRICTED</code>{" "}
          commands, and commands sent with range checks off or conversions
          disabled. ALL holds every manual command.
        </>
      ),
    },
    script: {
      kind: "held",
      text: (
        <>
          Held only if <code>HAZARDOUS</code> or <code>RESTRICTED</code>, in
          either mode. The script waits for approval and stops with an error if
          it's rejected. Skipping the hazardous prompt doesn't skip approval.
        </>
      ),
    },
  },
  {
    id: "send",
    layer: 0,
    name: "Send to target",
    where: "Interface",
    manual: {
      kind: "pass",
      text: (
        <>
          The command validator's <code>pre_check</code> runs, the interface
          writes the command to the target, then <code>post_check</code> runs. A
          false result is returned as an error. Command Sender can turn
          validation off.
        </>
      ),
    },
    script: {
      kind: "pass",
      text: (
        <>
          Same as manual, and a false result makes <code>cmd()</code> raise.
          Pass <code>validate: false</code> to skip the validator.
        </>
      ),
    },
  },
];

const KIND_LABEL = {
  pass: "Passes",
  prompt: "Prompt",
  held: "Held",
  block: "Rejected if not met",
  skip: "Not checked",
};

function Chip({ kind, children }) {
  return <span className={clsx(styles.chip, styles[kind])}>{children}</span>;
}

function Callout({ side, detail, dim }) {
  return (
    <div
      className={clsx(
        styles.callout,
        styles[`callout_${detail.kind}`],
        dim && styles.dim,
      )}
      data-lane={side === "manual" ? "Manual" : "Scripted"}
    >
      <Chip kind={detail.kind}>{KIND_LABEL[detail.kind]}</Chip>
      <div>{detail.text}</div>
    </div>
  );
}

function Connector() {
  return (
    <>
      <div className={styles.spacer} />
      <div className={styles.connector} aria-hidden="true" />
      <div className={styles.spacer} />
    </>
  );
}

function Endpoint({ children }) {
  return (
    <>
      <div className={styles.spacer} />
      <div className={clsx(styles.check, styles.endpoint)}>
        <span className={styles.name}>{children}</span>
      </div>
      <div className={styles.spacer} />
    </>
  );
}

export default function CommandFlow({ layer = 0 }) {
  const newCheck = layer > 0 ? CHECKS.find((c) => c.layer === layer) : null;
  const shown = CHECKS.filter((c) => c.layer <= layer);

  return (
    <div className={styles.root}>
      {newCheck?.enterprise ? (
        <div className={clsx(styles.edition, styles.editionEnterprise)}>
          <Chip kind="enterprise">Enterprise only</Chip>
          <span className={styles.notInCore}>Not in Core</span>
          <span className={styles.editionText}>{newCheck.core}</span>
        </div>
      ) : (
        <div className={styles.edition}>
          <Chip kind="skip">Core and Enterprise</Chip>
          <span className={styles.editionText}>
            Every COSMOS install does this.
          </span>
        </div>
      )}

      <div className={styles.spine}>
        <div className={clsx(styles.laneHead, styles.laneLeft)}>
          <span>Manual</span>
          <small>Command Sender, screens, other tools</small>
        </div>
        <div className={styles.laneHead} />
        <div className={styles.laneHead}>
          <span>Scripted</span>
          <small>Commands from a running script</small>
        </div>

        <Endpoint>Command sent</Endpoint>

        {shown.map((check) => {
          const isNew = check === newCheck;
          const dim = layer > 0 && !isNew;
          return (
            <React.Fragment key={check.id}>
              <Connector />
              <div className={styles.row}>
                <Callout side="manual" detail={check.manual} dim={dim} />
                <div
                  className={clsx(
                    styles.check,
                    isNew && styles.isNew,
                    check.enterprise && styles.isEnterprise,
                    dim && styles.dim,
                  )}
                >
                  <span className={styles.name}>{check.name}</span>
                  <span className={styles.where}>{check.where}</span>
                  {(isNew || check.enterprise) && (
                    <span className={styles.tags}>
                      {isNew && <Chip kind="new">New</Chip>}
                      {check.enterprise && (
                        <Chip kind="enterprise">Enterprise</Chip>
                      )}
                    </span>
                  )}
                </div>
                <Callout side="script" detail={check.script} dim={dim} />
              </div>
            </React.Fragment>
          );
        })}

        <Connector />
        <Endpoint>Target</Endpoint>
      </div>

      {layer === 3 && (
        <div className={clsx(styles.note, styles.noteInfo)}>
          <strong>Why scripts differ</strong>
          <span>
            Tools mark their commands as manual. Commands from inside a running
            script aren't manual, so Command Authority and Critical Commanding
            ALL mode don't apply to them.
          </span>
        </div>
      )}
      {layer === 4 && (
        <div className={clsx(styles.note, styles.noteHeld)}>
          <strong>Approving a held command</strong>
          <span>
            The Critical Cmd Approvers setting needs 1 to 10 different users to
            approve. The sender can't approve their own command. Each approver
            needs the permission matching the type:{" "}
            <code>approve_hazardous</code>, <code>approve_restricted</code>, or{" "}
            <code>approve_normal</code>. The built-in approver role has all
            three; operator has none.
          </span>
        </div>
      )}
    </div>
  );
}
