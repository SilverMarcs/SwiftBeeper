package notifications

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"time"

	"maunium.net/go/mautrix"
	"maunium.net/go/mautrix/crypto/backup"
	"maunium.net/go/mautrix/crypto/goolm/session"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

// Keep only the most recent encrypted backup per room and sending device.
// A new session or a different backup key must go through server validation.
type sessionBackup struct {
	ID   id.SessionID                                          `json:"session_id"`
	Data backup.EncryptedSessionData[backup.MegolmSessionData] `json:"session_data"`
}

func decryptWithBackup(ctx context.Context, cli *mautrix.Client, req Request, sender id.UserID,
	content json.RawMessage, store cache) (string, json.RawMessage, error) {
	var encrypted event.EncryptedEventContent
	if err := json.Unmarshal(content, &encrypted); err != nil {
		return "", nil, err
	}
	if encrypted.Algorithm != id.AlgorithmMegolmV1 {
		return "", nil, errors.New("unsupported encryption")
	}
	keyBytes, err := base64.StdEncoding.DecodeString(req.BackupKey)
	if err != nil {
		return "", nil, err
	}
	key, err := backup.MegolmBackupKeyFromBytes(keyBytes)
	if err != nil {
		return "", nil, err
	}
	publicKey := base64.RawStdEncoding.EncodeToString(key.PublicKey().Bytes())
	slot := req.RoomID.String() + "\x00" + sender.String() + "\x00" + string(encrypted.SenderKey) + "\x00" + publicKey
	var cached sessionBackup
	if raw := store.read("sessions", slot, 24*time.Hour); raw != nil &&
		json.Unmarshal(raw, &cached) == nil && cached.ID == encrypted.SessionID {
		if typ, body, err := cached.open(key, req.RoomID, &encrypted); err == nil {
			return typ, body, nil
		}
	}
	version, err := cli.GetKeyBackupLatestVersion(ctx)
	if err != nil {
		return "", nil, err
	}
	if version == nil || version.Algorithm != id.KeyBackupAlgorithmMegolmBackupV1 || string(version.AuthData.PublicKey) != publicKey {
		return "", nil, errors.New("backup key mismatch")
	}
	data, err := cli.GetKeyBackupForRoomAndSession(ctx, version.Version, req.RoomID, encrypted.SessionID)
	if err != nil {
		return "", nil, err
	}
	if data == nil {
		return "", nil, errors.New("missing session backup")
	}
	fresh := sessionBackup{ID: encrypted.SessionID, Data: data.SessionData}
	// mautrix decrypts in place. Serialize the ciphertext before opening
	// it, but only persist it after the message and room have been verified.
	raw, marshalErr := json.Marshal(&fresh)
	typ, body, err := fresh.open(key, req.RoomID, &encrypted)
	if err == nil && marshalErr == nil {
		store.write("sessions", slot, raw)
	}
	return typ, body, err
}

func (s *sessionBackup) open(key *backup.MegolmBackupKey, roomID id.RoomID, encrypted *event.EncryptedEventContent) (string, json.RawMessage, error) {
	if s.Data.Ephemeral.PublicKey == nil || len(s.Data.Ciphertext) == 0 || len(s.Data.Ciphertext)%16 != 0 {
		return "", nil, errors.New("invalid encrypted session backup")
	}
	roomKey, err := s.Data.Decrypt(key)
	if err != nil {
		return "", nil, err
	}
	if roomKey.Algorithm != id.AlgorithmMegolmV1 || (encrypted.SenderKey != "" && roomKey.SenderKey != encrypted.SenderKey) {
		return "", nil, errors.New("session mismatch")
	}
	inbound, err := session.NewMegolmInboundSessionFromExport([]byte(roomKey.SessionKey))
	if err != nil {
		return "", nil, err
	}
	if inbound.ID() != encrypted.SessionID {
		return "", nil, errors.New("session ID mismatch")
	}
	plain, _, err := inbound.Decrypt(encrypted.MegolmCiphertext)
	if err != nil {
		return "", nil, err
	}
	var decrypted struct {
		RoomID  id.RoomID       `json:"room_id"`
		Type    string          `json:"type"`
		Content json.RawMessage `json:"content"`
	}
	if err = json.Unmarshal(plain, &decrypted); err != nil {
		return "", nil, err
	}
	if decrypted.RoomID != roomID {
		return "", nil, errors.New("decrypted room mismatch")
	}
	return decrypted.Type, decrypted.Content, nil
}
