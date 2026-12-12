package config

import (
	"errors"
	"time"

	"github.com/cli/cli/v2/internal/flock"
)

const (
	refreshOutcomeDone                 = "done"
	refreshOutcomeAlreadyFresh         = "already_fresh"
	refreshOutcomeRejectedAdopted      = "rejected_adopted"
	refreshOutcomeRejectedRemoved      = "rejected_removed"
	refreshOutcomeRejectedRemoveFailed = "rejected_remove_failed"
	refreshOutcomeRejectedKept         = "rejected_kept"
	refreshOutcomeExchangeFailed       = "exchange_failed"
	refreshOutcomeInvalidResponse      = "invalid_response"
	refreshOutcomePersistFailed        = "persist_failed"
	refreshOutcomeSkipped              = "skipped"
	refreshOutcomeStorageUnwritable    = "storage_unwritable"
	refreshOutcomeReadFailed           = "read_failed"
	refreshOutcomeReloadFailed         = "reload_failed"
	refreshOutcomeIncomplete           = "incomplete"
)

const (
	refreshLockStateHeld         = "held"
	refreshLockStateInaccessible = "inaccessible"
	refreshLockStateTimeout      = "timeout"
	refreshLockStateUnavailable  = "unavailable"
)

const (
	refreshStorageKeyring   = "keyring"
	refreshStoragePlaintext = "plaintext"
	refreshStorageUnknown   = "unknown"
)

type refreshAttempt struct {
	outcome, storage                                     string
	lockWait, preflight, exchange, exchangeWall, persist time.Duration
}

func refreshLockState(lockErr error) string {
	switch {
	case lockErr == nil:
		return refreshLockStateHeld
	case isRefreshLockInaccessible(lockErr):
		return refreshLockStateInaccessible
	case errors.Is(lockErr, flock.ErrTimeout):
		return refreshLockStateTimeout
	default:
		return refreshLockStateUnavailable
	}
}

func refreshStorageType(secure bool) string {
	if secure {
		return refreshStorageKeyring
	}
	return refreshStoragePlaintext
}

func (c *AuthConfig) refreshLogCommand() string {
	if command := c.logCommand.Load(); command != nil {
		return *command
	}
	return "unknown"
}
