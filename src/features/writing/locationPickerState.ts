import type { Coordinates } from '../../services/location';

export type MapRegion = Coordinates & {
  readonly latitudeDelta: number;
  readonly longitudeDelta: number;
};

export type LocationPickerState = {
  readonly committedCoords?: Coordinates;
  readonly selectedCoords: Coordinates;
  readonly region: MapRegion;
};

type CreateLocationPickerStateInput = {
  readonly committedCoords?: Coordinates | null;
  readonly currentCoords?: Coordinates | null;
  readonly fallbackCoords?: Coordinates;
};

const DEFAULT_FALLBACK_COORDS: Coordinates = {
  latitude: 37.5665,
  longitude: 126.978,
};

const DEFAULT_DELTA = 0.02;

export const toMapRegion = (coords: Coordinates): MapRegion => ({
  ...coords,
  latitudeDelta: DEFAULT_DELTA,
  longitudeDelta: DEFAULT_DELTA,
});

export const areSameCoordinates = (left: Coordinates | undefined, right: Coordinates): boolean =>
  left != null && left.latitude === right.latitude && left.longitude === right.longitude;

export const shouldApplyCurrentLocationLabel = (
  selectedCoords: Coordinates | undefined,
  currentCoords: Coordinates,
): boolean => areSameCoordinates(selectedCoords, currentCoords);

export const createLocationPickerState = ({
  committedCoords,
  currentCoords,
  fallbackCoords = DEFAULT_FALLBACK_COORDS,
}: CreateLocationPickerStateInput): LocationPickerState => {
  const selectedCoords = committedCoords ?? currentCoords ?? fallbackCoords;
  return {
    committedCoords: committedCoords ?? undefined,
    selectedCoords,
    region: toMapRegion(selectedCoords),
  };
};

export const selectMapCoordinate = (
  state: LocationPickerState,
  selectedCoords: Coordinates,
): LocationPickerState => ({
  ...state,
  selectedCoords,
  region: toMapRegion(selectedCoords),
});

export const selectCurrentLocation = (
  state: LocationPickerState,
  currentCoords: Coordinates,
): LocationPickerState => selectMapCoordinate(state, currentCoords);

export const cancelLocationSelection = (state: LocationPickerState): Coordinates | undefined => state.committedCoords;

export const confirmLocationSelection = (state: LocationPickerState): Coordinates => state.selectedCoords;
