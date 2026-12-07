package dispatch

import (
	"encoding/json"
	"testing"

	"go.mau.fi/gomuks/pkg/hicli/database"
)

func TestSentFromNetwork(t *testing.T) {
	tests := []struct {
		name      string
		content   string
		decrypted string
		want      bool
	}{
		{"sent in Slack", `{"msgtype":"m.text","body":"hi","fi.mau.double_puppet_source":"mautrix-slack"}`, "", true},
		{"sent in Relay", `{"msgtype":"m.text","body":"hi"}`, "", false},
		{"encrypted, sent in WhatsApp", `{"algorithm":"m.megolm.v1.aes-sha2"}`, `{"msgtype":"m.text","body":"hi","fi.mau.double_puppet_source":"mautrix-whatsapp"}`, true},
		{"encrypted, sent in Relay", `{"algorithm":"m.megolm.v1.aes-sha2"}`, `{"msgtype":"m.text","body":"hi"}`, false},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			evt := &database.Event{Content: json.RawMessage(test.content)}
			if test.decrypted != "" {
				evt.Decrypted = json.RawMessage(test.decrypted)
			}
			if got := sentFromNetwork(evt); got != test.want {
				t.Fatalf("sentFromNetwork = %v, want %v", got, test.want)
			}
		})
	}
}
