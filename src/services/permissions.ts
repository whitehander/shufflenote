import * as Location from 'expo-location';

export enum PermissionType {
  Location = 'location',
}

export const requestLocationPermission = async () => {
  const { status } = await Location.requestForegroundPermissionsAsync();
  return status === Location.PermissionStatus.GRANTED;
};
