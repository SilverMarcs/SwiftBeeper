package dispatch

import (
	"context"
	"encoding/json"

	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

// loadRoomFeatures reads the features each room's bridge declares. Rooms
// without a bridge declare none and are left out, as are features the core
// can't read.
func (s *Dispatcher) loadRoomFeatures(ctx context.Context, roomArgs []any) (map[id.RoomID]*event.RoomFeatures, error) {
	result := make(map[id.RoomID]*event.RoomFeatures)
	if len(roomArgs) == 0 {
		return result, nil
	}
	rows, err := s.rt.Client().DB.Query(ctx, `SELECT cs.room_id, e.content
		FROM current_state cs JOIN event e ON e.rowid=cs.event_rowid
		WHERE cs.room_id IN (`+sqlSlots(len(roomArgs))+`)
		  AND cs.event_type='`+event.StateBeeperRoomFeatures.Type+`' AND cs.state_key=''`, roomArgs...)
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
		var features event.RoomFeatures
		if json.Unmarshal(content, &features) == nil {
			result[roomID] = &features
		}
	}
	return result, rows.Err()
}

// roomFeatures is one room's declared features; rooms that declare none
// get the zero value.
func (s *Dispatcher) roomFeatures(ctx context.Context, roomID id.RoomID) event.RoomFeatures {
	features, _ := s.loadRoomFeatures(ctx, []any{roomID})
	if declared := features[roomID]; declared != nil {
		return *declared
	}
	return event.RoomFeatures{}
}
