import {
  cancelLocationSelection,
  confirmLocationSelection,
  createLocationPickerState,
  selectCurrentLocation,
  selectMapCoordinate,
  shouldApplyCurrentLocationLabel,
} from '../locationPickerState';

interface TestCase {
  readonly name: string;
  readonly run: () => void;
}

const equal = <T>(actual: T, expected: T, message: string): void => {
  if (actual !== expected) {
    throw new Error(`${message}: expected ${String(expected)}, got ${String(actual)}`);
  }
};

const tests: readonly TestCase[] = [
  {
    name: 'keeps committed coordinates on cancel and applies selected coordinates on confirm',
    run: () => {
      const committed = { latitude: 37.5665, longitude: 126.978 };
      const selected = { latitude: 35.1796, longitude: 129.0756 };
      const state = createLocationPickerState({ committedCoords: committed, currentCoords: null });
      const moved = selectMapCoordinate(state, selected);

      const cancelled = cancelLocationSelection(moved);
      const confirmed = confirmLocationSelection(moved);

      equal(cancelled?.latitude, committed.latitude, 'cancel should keep committed latitude');
      equal(cancelled?.longitude, committed.longitude, 'cancel should keep committed longitude');
      equal(confirmed.latitude, selected.latitude, 'confirm should apply selected latitude');
      equal(confirmed.longitude, selected.longitude, 'confirm should apply selected longitude');
    },
  },
  {
    name: 'selects current location for auto map positioning',
    run: () => {
      const current = { latitude: 37.5519, longitude: 126.9918 };
      const state = createLocationPickerState({ committedCoords: null, currentCoords: current });
      const selected = selectCurrentLocation(state, current);

      equal(state.selectedCoords.latitude, current.latitude, 'initial picker should center on current latitude');
      equal(state.region.latitude, current.latitude, 'initial map region should use current latitude');
      equal(selected.selectedCoords.longitude, current.longitude, 'current-location action should select current longitude');
      equal(selected.region.longitude, current.longitude, 'current-location action should recenter map longitude');
    },
  },
  {
    name: 'keeps committed location ahead of current location and ignores stale current labels',
    run: () => {
      const committed = { latitude: 35.1796, longitude: 129.0756 };
      const current = { latitude: 37.5519, longitude: 126.9918 };
      const state = createLocationPickerState({ committedCoords: committed, currentCoords: current });

      equal(state.selectedCoords.latitude, committed.latitude, 'committed latitude should win over current latitude');
      equal(state.selectedCoords.longitude, committed.longitude, 'committed longitude should win over current longitude');
      equal(
        shouldApplyCurrentLocationLabel(state.selectedCoords, current),
        false,
        'late current-location label should not replace a selected location label',
      );
      equal(
        shouldApplyCurrentLocationLabel(current, current),
        true,
        'current-location label should apply only while current coordinates are still selected',
      );
    },
  },
];

for (const test of tests) {
  test.run();
  console.log(`PASS ${test.name}`);
}
