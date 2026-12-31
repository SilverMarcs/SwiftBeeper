package dispatch

import (
	"context"
	"database/sql"
	"encoding/json"
	"strings"

	"maunium.net/go/mautrix/id"

	"relay/core/internal/wire"
)

// roomBridge is what a room's m.bridge state says about its login.
type roomBridge struct {
	// protocolID is the bridge type, such as "slackgo", which matches the
	// bridge's key in com.beeper.bridge_state.
	protocolID string
	// receiver is the remote ID of the login the room belongs to, for
	// bridges that keep a room per login.
	receiver string
}

// bridgeInfoContent is the part of an m.bridge event the core reads.
type bridgeInfoContent struct {
	Protocol struct {
		ID string `json:"id"`
	} `json:"protocol"`
	Channel struct {
		Receiver string `json:"fi.mau.receiver"`
	} `json:"channel"`
}

// loadRoomBridges reads the m.bridge state of each room. A room can hold
// several, such as stale ones from an earlier bridge, so each keeps all.
func (s *Dispatcher) loadRoomBridges(ctx context.Context, roomArgs []any) (map[id.RoomID][]roomBridge, error) {
	result := make(map[id.RoomID][]roomBridge)
	if len(roomArgs) == 0 {
		return result, nil
	}
	rows, err := s.rt.Client().DB.Query(ctx, `SELECT cs.room_id, e.content
		FROM current_state cs JOIN event e ON e.rowid=cs.event_rowid
		WHERE cs.room_id IN (`+sqlSlots(len(roomArgs))+`) AND cs.event_type='m.bridge'
		ORDER BY cs.room_id, cs.state_key`, roomArgs...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var roomID id.RoomID
		var content []byte
		if err = rows.Scan(&roomID, &content); err != nil {
			return nil, err
		}
		var info bridgeInfoContent
		if json.Unmarshal(content, &info) != nil || info.Protocol.ID == "" {
			continue
		}
		result[roomID] = append(result[roomID], roomBridge{
			protocolID: info.Protocol.ID,
			receiver:   info.Channel.Receiver,
		})
	}
	return result, rows.Err()
}

// repliesInThreads reports whether the room's network replies in threads, as
// Slack does in channels and DMs alike.
func (s *Dispatcher) repliesInThreads(ctx context.Context, roomID id.RoomID) bool {
	bridges, err := s.loadRoomBridges(ctx, []any{roomID})
	if err != nil {
		return false
	}
	for _, bridge := range bridges[roomID] {
		if capabilitiesForBridge(bridge.protocolID).Threads {
			return true
		}
	}
	return false
}

// fillNetworkDetails adds the network logos and workspaces that bridges
// publish in their rooms' m.bridge state: the protocol's avatar is the
// network's logo, and on Slack the network section is the login's workspace.
func (s *Dispatcher) fillNetworkDetails(ctx context.Context, accounts []wire.Account) error {
	// Grouped by network section, so WhatsApp communities or Discord servers
	// add a row each, not one per room. CROSS JOIN keeps room as the outer
	// loop: a primary key lookup per room instead of a scan of all state.
	rows, err := s.rt.Client().DB.Query(ctx, `SELECT json_extract(e.content,'$.protocol.id'),
		       MAX(COALESCE(json_extract(e.content,'$.protocol.avatar_url'),'')),
		       COALESCE(json_extract(e.content,'$.network.id'),''),
		       MAX(COALESCE(json_extract(e.content,'$.network.displayname'),'')),
		       MAX(COALESCE(json_extract(e.content,'$.network.avatar_url'),''))
		FROM room r
		CROSS JOIN current_state cs ON cs.room_id=r.room_id AND cs.event_type='m.bridge'
		JOIN event e ON e.rowid=cs.event_rowid
		GROUP BY 1, 3`)
	if err != nil {
		return err
	}
	defer rows.Close()
	logos := make(map[string]string)
	networks := make(map[string]wire.Workspace)
	for rows.Next() {
		var protocolID sql.NullString
		var logo, networkID, networkName, networkImage string
		if err = rows.Scan(&protocolID, &logo, &networkID, &networkName, &networkImage); err != nil {
			return err
		}
		if !protocolID.Valid {
			continue
		}
		if logo != "" {
			logos[protocolID.String] = logo
		}
		if networkID != "" {
			networks[protocolID.String+"\x00"+networkID] = wire.Workspace{ID: networkID, Name: networkName, ImgURL: networkImage}
		}
	}
	if err = rows.Err(); err != nil {
		return err
	}
	for index := range accounts {
		account := &accounts[index]
		account.NetworkImgURL = logos[account.BridgeID]
		if account.Workspace == nil {
			continue
		}
		// A copy: the cached accounts share the pointer.
		workspace := *account.Workspace
		if network, ok := networks[account.BridgeID+"\x00"+workspace.ID]; ok {
			if network.Name != "" {
				workspace.Name = network.Name
			}
			workspace.ImgURL = network.ImgURL
		}
		account.Workspace = &workspace
	}
	return nil
}

// A bridge publishes the Slack workspace or Discord server under network.
// The protocol image identifies Discord itself, regardless of server.
type notificationArtwork struct {
	Icon           string `json:"icon,omitempty"`
	DiscordServer  string `json:"discordServer,omitempty"`
	SlackWorkspace string `json:"slackWorkspace,omitempty"`
}

func (s *Dispatcher) notificationArtwork(ctx context.Context) (map[id.RoomID]notificationArtwork, error) {
	cli := s.rt.Client()
	if cli == nil || cli.Account == nil {
		return nil, nil
	}
	// As in fillNetworkDetails, CROSS JOIN looks up each room's state.
	rows, err := cli.DB.Query(ctx, `SELECT cs.room_id, json_extract(e.content, '$.protocol.id'),
		       COALESCE(json_extract(e.content, '$.network.avatar_url'), ''),
		       COALESCE(json_extract(e.content, '$.network.displayname'), ''),
		       COALESCE(json_extract(e.content, '$.protocol.avatar_url'), '')
		FROM room r
		CROSS JOIN current_state cs ON cs.room_id=r.room_id AND cs.event_type='m.bridge'
		JOIN event e ON e.rowid=cs.event_rowid
		WHERE json_extract(e.content, '$.protocol.id') IN ('slackgo','slack','discordgo','discord')
		  AND COALESCE(r.dm_user_id,'')=''
		ORDER BY e.rowid`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	artwork := make(map[id.RoomID]notificationArtwork)
	for rows.Next() {
		var room id.RoomID
		var protocolID, icon, name, logo string
		if err := rows.Scan(&room, &protocolID, &icon, &name, &logo); err != nil {
			return nil, err
		}
		var art notificationArtwork
		if strings.HasPrefix(icon, "mxc://") {
			art.Icon = icon
		}
		if networkFromBridgeID(protocolID) == "Discord" {
			art.DiscordServer = strings.TrimSpace(name)
			if art.Icon == "" && art.DiscordServer == "" && strings.HasPrefix(logo, "mxc://") {
				art.Icon = logo
			}
		} else {
			art.SlackWorkspace = strings.TrimSpace(name)
		}
		if art != (notificationArtwork{}) {
			artwork[room] = art
		}
	}
	return artwork, rows.Err()
}
